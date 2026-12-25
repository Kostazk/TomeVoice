// Articles saved to Instapaper, from a computer's browser say, come to the
// library by themselves: each time the app opens or comes back, Instapaper is
// asked what is new since the last time. It is asked in the reader's own
// name, with an access token they made on its site for their own account
// (https://www.instapaper.com/developers), kept with the app's passwords.
// What is quoted here is highlighted there, unless the reader would rather
// not; nothing else there is changed, but for what is finished here being
// archived there, for a reader who has asked for that.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import 'article.dart';
import 'article_browser.dart' show articleOnWifi;
import 'article_metadata.dart';
import 'html_tree.dart';
import 'library_store.dart';
import 'marks.dart';
import 'picture_words.dart';
import 'prefs.dart';
import 'quote_files.dart' show openlyKept;
import 'safe_file.dart';
import 'secrets.dart';
import 'shared_text.dart';
import 'sources/net.dart' show friendlyError;
import 'speech_service.dart' show PickedFile;

/// Something saved there. [url] is null for what has no page of its own (an
/// email, a note); [tries] and [why] say how reading it here has gone.
class Kept {
  const Kept(this.id, {this.url, this.title, this.tags = const [], this.time = 0, this.tries = 0, this.why});

  final int id;
  final Uri? url;
  final String? title;
  final List<String> tags;

  /// When it was saved there, in seconds since 1970.
  final int time;
  final int tries;
  final String? why;

  /// What it is called here until it is an article.
  String get name => title ?? url?.host ?? 'Untitled';

  Kept failed(String why) => Kept(id, url: url, title: title, tags: tags, time: time, tries: tries + 1, why: why);

  Map<String, Object?> toJson() => {
        'id': id,
        if (url != null) 'url': '$url',
        if (title != null) 'title': title,
        if (tags.isNotEmpty) 'tags': tags,
        if (time > 0) 'time': time,
        if (tries > 0) 'tries': tries,
        if (why != null) 'why': why,
      };

  /// From the file here, or, its tags being objects, from Instapaper.
  static Kept? of(Object? raw) {
    if (raw is! Map || raw['id'] is! int) return null;
    final title = raw['title'], why = raw['why'], tags = raw['tags'], tries = raw['tries'], time = raw['time'];
    final url = raw['url'] is String ? Uri.tryParse(raw['url'] as String) : null;
    return Kept(
      raw['id'] as int,
      url: url != null && const {'http', 'https'}.contains(url.scheme) && url.host.isNotEmpty ? url : null,
      title: title is String && title.trim().isNotEmpty ? title.trim() : null,
      tags: [
        if (tags is List)
          for (final t in tags)
            if (t is Map ? t['name'] : t case final String name when name.trim().isNotEmpty) name.trim(),
      ],
      time: time is int ? time : 0,
      tries: tries is int ? tries : 0,
      why: why is String ? why : null,
    );
  }
}

/// What Instapaper said instead of an answer, in words for the reader.
class InstapaperProblem implements Exception {
  const InstapaperProblem(this.message, {this.refused = false, this.status = 0});
  final String message;

  /// The token is not one it knows, or not any more.
  final bool refused;

  /// The status it answered with; 0 when it was not asked.
  final int status;

  @override
  String toString() => message;
}

/// What one look there brought, and what could not be read here for the first
/// time.
typedef Arrivals = ({List<LibraryEntry> added, List<PickedFile> files, List<Kept> missed});

class Instapaper extends ChangeNotifier {
  Instapaper._()
      : _api = Uri.parse('https://www.instapaper.com/api/2/'),
        _onWifi = articleOnWifi;

  @visibleForTesting
  Instapaper.forTests(this._api) : _onWifi = (() async => true);

  static final instance = Instapaper._();

  static const _key = 'instapaper';

  /// Reading one is tried this often by itself.
  static const _tries = 3;

  final Uri _api;
  final Future<bool> Function() _onWifi;

  LibraryStore? _store;
  AppLifecycleListener? _life;
  Timer? _soon;
  Timer? _marked;
  Future<void>? _running;
  Future<void>? _opened;

  /// Whose account it is, as Instapaper calls them; null with none.
  String? account;

  /// How many were there when it was connected, less those asked for since.
  int before = 0;

  /// Whether what is finished here is archived there.
  bool archives = false;

  /// Whether what is quoted here is highlighted there.
  bool highlights = true;

  /// How many quotes wait to be highlighted there, and until when they do:
  /// an account that is not paid for may highlight five a month.
  int waiting = 0;
  DateTime? resting;

  /// When it last answered.
  DateTime? checked;

  /// Why it did not, the last time.
  String? problem;

  /// Whether it is being asked now, or what it said being read.
  bool get busy => _running != null;

  /// Seconds since 1970: from when what is saved there comes here, and up to
  /// when that is known.
  int _from = 0;
  int _since = 0;
  final _queue = <int, Kept>{};

  /// Those that came, or are not wanted, and when each was saved there: saved
  /// again since, it is asked for again.
  final _done = <int, int>{};

  /// Those that are articles here, by the article's id: to be archived there
  /// once finished.
  final _here = <int, String>{};

  /// Each article here that came from there, or was there too, by its id here:
  /// kept on once it is archived, as it can still be highlighted.
  final _there = <String, int>{};

  /// The quotes highlighted there, or that it would not take. Those made
  /// before [_lit], as this was turned on, are not sent.
  final _sent = <String>{};
  DateTime _lit = DateTime.now().toUtc();

  /// Those that could not be read here.
  List<Kept> get missed => [for (final k in _queue.values) if (k.tries > 0) k];

  final _arrivals = StreamController<Arrivals>.broadcast();

  /// What has come, for the library to show (and its files to import).
  Stream<Arrivals> get arrivals => _arrivals.stream;

  File _file(LibraryStore store) => File('${store.root.path}/instapaper.json');

  /// What was kept of [store], read once: whoever asks meanwhile waits for
  /// it, and does not write over it.
  Future<void> open(LibraryStore store) {
    if (_opened case final had? when identical(_store, store)) return had;
    _store = store;
    return _opened = _open(store);
  }

  Future<void> _open(LibraryStore store) async {
    try {
      final raw = jsonDecode(await _file(store).readAsString()) as Map;
      final checkedAt = raw['checked'];
      account = raw['account'] as String?;
      before = raw['before'] as int? ?? 0;
      archives = raw['archives'] == true;
      checked = checkedAt is int ? DateTime.fromMillisecondsSinceEpoch(checkedAt * 1000) : null;
      _from = raw['from'] as int? ?? 0;
      _since = raw['since'] as int? ?? 0;
      for (final e in raw['queue'] as List? ?? const []) {
        if (Kept.of(e) case final k?) _queue[k.id] = k;
      }
      final done = raw['done'], here = raw['here'];
      // At first only their ids were kept.
      if (done is List) _done.addAll({for (final id in done.whereType<int>()) id: _since});
      if (done is Map) {
        _done.addAll({
          for (final MapEntry(:key, :value) in done.entries)
            if ((int.tryParse('$key'), value) case (final int id, final int time)) id: time,
        });
      }
      if (here is Map) {
        _here.addAll({
          for (final MapEntry(:key, :value) in here.entries)
            if ((int.tryParse('$key'), value) case (final int id, final String entry)) id: entry,
        });
      }
      // Before they were kept: those still to be archived.
      _there.addAll({for (final MapEntry(:key, :value) in _here.entries) value: key});
      if (raw['there'] case final Map<Object?, Object?> there) {
        _there.addAll({
          for (final MapEntry(:key, :value) in there.entries)
            if (value is int) '$key': value,
        });
      }
      highlights = raw['highlights'] != false;
      _sent.addAll([...(raw['sent'] as List? ?? const []).whereType<String>()]);
      _lit = DateTime.tryParse('${raw['lit']}')?.toUtc() ?? _lit;
      resting = DateTime.tryParse('${raw['resting']}')?.toUtc();
    } on Object {
      // Not connected yet.
    }
    // A backup brought here carries no passwords.
    if ((await Secrets.of(store.root))[_key] == null) account = null;
    notifyListeners();
  }

  Future<void> _keep() async {
    final store = _store;
    if (store == null || RestoreGate.shut) return;
    // Enough to know again what a look back a minute may list twice.
    for (final Map<Object, Object> old in [_done, _here, _there]) {
      while (old.length > 2000) {
        old.remove(old.keys.first);
      }
    }
    await writeSafely(
      _file(store),
      jsonEncode({
        'account': account,
        'before': before,
        if (archives) 'archives': true,
        if (checked case final at?) 'checked': at.millisecondsSinceEpoch ~/ 1000,
        'from': _from,
        'since': _since,
        'queue': [for (final k in _queue.values) k.toJson()],
        'done': {for (final e in _done.entries) '${e.key}': e.value},
        'here': {for (final e in _here.entries) '${e.key}': e.value},
        'there': _there,
        if (!highlights) 'highlights': false,
        if (_sent.isNotEmpty) 'sent': [..._sent],
        'lit': _lit.toIso8601String(),
        if (resting case final until?) 'resting': until.toIso8601String(),
      }),
    );
  }

  /// Look a moment after the app opens, and when it comes back.
  void start(LibraryStore store) {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    unawaited(open(store));
    Timer(const Duration(seconds: 5), () => unawaited(_look()));
    // A while after it is made: it may be undone, or have a note coming.
    MarkStore.instance.changes.addListener(() {
      _marked?.cancel();
      if (account == null || !highlights) return;
      _marked = Timer(const Duration(seconds: 20), () => unawaited(sendHighlights(store)));
    });
    _life ??= AppLifecycleListener(onResume: () {
      final last = checked;
      if (last != null && DateTime.now().difference(last).abs() < const Duration(minutes: 2)) return;
      _soon?.cancel();
      _soon = Timer(const Duration(seconds: 2), () => unawaited(_look()));
    });
  }

  Future<void> _look() async {
    final store = _store;
    if (store != null && account != null) await syncNow(store);
  }

  /// Connect with [token], made by the reader on Instapaper's site. What is
  /// saved there from now on comes here. Throws [InstapaperProblem].
  Future<void> connect(LibraryStore store, String token) async {
    await open(store);
    final t = token.trim();
    if (t.isEmpty || RegExp(r'\s').hasMatch(t)) {
      throw const InstapaperProblem('That does not look like an access token.');
    }
    final (me, at) = await _ask('me', token: t);
    final (home, _) = await _ask('bookmarks', query: {'section': 'home', 'limit': '1'}, token: t);
    await (await Secrets.of(store.root)).set(_key, t);
    final name = me['username'];
    account = name is String && name.isNotEmpty ? name : 'your account';
    before = home['total'] as int? ?? 0;
    _from = _since = at;
    _queue.clear();
    _done.clear();
    _here.clear();
    _there.clear();
    _sent.clear();
    archives = false;
    highlights = true;
    _lit = DateTime.now().toUtc();
    resting = null;
    waiting = 0;
    problem = null;
    checked = DateTime.now();
    await _keep();
    notifyListeners();
  }

  /// Forget the token. What has come stays, here and there.
  Future<void> disconnect(LibraryStore store) async {
    await open(store);
    await (await Secrets.of(store.root)).set(_key, null);
    account = null;
    problem = null;
    before = 0;
    archives = false;
    _queue.clear();
    _here.clear();
    _there.clear();
    waiting = 0;
    resting = null;
    await _keep();
    notifyListeners();
  }

  /// Archive there what is finished here, or no longer.
  Future<void> archiveFinished(LibraryStore store, {required bool on}) async {
    await open(store);
    if (archives == on) return;
    archives = on;
    await _keep();
    notifyListeners();
    if (on) await syncNow(store);
  }

  /// Highlight there what is quoted here from now on, or no longer.
  Future<void> highlightQuotes(LibraryStore store, {required bool on}) async {
    await open(store);
    if (highlights == on) return;
    highlights = on;
    if (on) _lit = DateTime.now().toUtc();
    waiting = 0;
    await _keep();
    notifyListeners();
  }

  Future<void>? _sending;

  /// The quotes made since it was asked for, of articles that are there too,
  /// highlighted there, the first made first. Never throws: what it would not
  /// take now is sent at a later look. [now] is a test's.
  Future<void> sendHighlights(LibraryStore store, {DateTime? now}) =>
      _sending ??= _sendHighlights(store, (now ?? DateTime.now()).toUtc()).whenComplete(() {
        _sending = null;
        notifyListeners();
      });

  Future<void> _sendHighlights(LibraryStore store, DateTime now) async {
    await open(store);
    if (account == null || !highlights || RestoreGate.shut) return;
    final may = await openlyKept(store);
    final quotes = [
      for (final m in MarkStore.instance.all.reversed)
        if (m.kind == MarkKind.quote && m.created.isAfter(_lit) && _there.containsKey(m.bookId) && !_sent.contains(m.id) &&
            m.text.trim().isNotEmpty && may(m))
          m,
    ];
    waiting = quotes.length;
    if (resting case final until?) {
      if (now.isBefore(until)) return;
      resting = null;
    }
    for (final m in quotes) {
      if (account == null || !highlights) return;
      try {
        await _ask('bookmarks/${_there[m.bookId]}/highlights', body: {
          'text': m.text.trim(),
          if (m.note case final note? when note.trim().isNotEmpty) 'note': note.trim(),
        });
      } on InstapaperProblem catch (e) {
        if (e.status == HttpStatus.forbidden) {
          // This month's are used up: from the first of the next.
          resting = DateTime.utc(now.year, now.month + 1);
          await _keep();
          return;
        }
        // It has that one, or not the article any more: never to be sent.
        if (e.status != HttpStatus.badRequest && e.status != HttpStatus.notFound) return;
      } on Object {
        return;
      }
      _sent.add(m.id);
      waiting--;
      await _keep();
    }
  }

  /// The [most] saved last of those that were there before it was connected
  /// and have not been asked for yet.
  Future<void> bringEarlier(LibraryStore store, {int most = 20}) async {
    await open(store);
    try {
      final old = <Object?>[];
      for (var offset = 0; offset < 10000;) {
        final (page, _) = await _ask('bookmarks', query: {'section': 'home', 'limit': '500', 'offset': '$offset'});
        final marks = page['bookmarks'];
        if (marks is! List) break;
        old.addAll([
          for (final m in marks)
            if (m is Map && !_done.containsKey(m['id']) && !_queue.containsKey(m['id']) && _timeOf(m) < _from) m,
        ]);
        offset += marks.length;
        if (marks.length < 500) break;
      }
      _line([...old.take(most)], since: 0);
      before = old.length > most ? old.length - most : 0;
      await _keep();
    } on Object catch (e) {
      problem = _words(e);
      notifyListeners();
      return;
    }
    await syncNow(store);
  }

  /// [id] is not wanted here after all.
  Future<void> dismiss(int id) async {
    final k = _queue.remove(id);
    if (k == null) return;
    _done[id] = k.time;
    await _keep();
    notifyListeners();
  }

  /// Ask what is new, and read it. [again] tries once more what could not be
  /// read. Never throws: [problem] says what went wrong.
  Future<void> syncNow(LibraryStore store, {bool again = false}) =>
      _running ??= _sync(store, again).whenComplete(() {
        _running = null;
        notifyListeners();
      });

  Future<void> _sync(LibraryStore store, bool again) async {
    await open(store);
    if (account == null || RestoreGate.shut || store.readOnly) return;
    notifyListeners();
    try {
      await _list();
      problem = null;
      checked = DateTime.now();
      await _keep();
    } on Object catch (e) {
      // What is in line waits for it too.
      problem = _words(e);
      return;
    }
    await sendHighlights(store);
    await _archive(store);
    await _readQueue(store, again);
  }

  /// What came from there and is finished here goes to its archive, once.
  Future<void> _archive(LibraryStore store) async {
    if (!archives || _here.isEmpty) return;
    final finished = {
      for (final e in await store.list(all: true))
        if (e.finished) e.id,
    };
    for (final MapEntry(key: id, value: entry) in [..._here.entries]) {
      if (!finished.contains(entry)) continue;
      if (!archives || account == null) return;
      try {
        await _ask('bookmarks/$id/move', body: {'section': 'archive'});
      } on InstapaperProblem catch (e) {
        // It is there no more; anything else is tried at the next look.
        if (e.status != HttpStatus.badRequest && e.status != HttpStatus.notFound) return;
      } on Object {
        return;
      }
      _here.remove(id);
      await _keep();
    }
  }

  /// Everything changed since the last time: what is new goes in the queue.
  Future<void> _list() async {
    int? next;
    for (var offset = 0; offset < 10000;) {
      final (page, at) =
          await _ask('bookmarks', query: {'since': '${_since < 1 ? 1 : _since}', 'limit': '500', 'offset': '$offset'});
      next ??= at;
      final marks = page['bookmarks'], gone = page['deleted_ids'];
      _line(marks, since: _from);
      if (gone is List) {
        for (final id in gone) {
          _queue.remove(id);
          _here.remove(id);
          _there.removeWhere((_, there) => there == id);
        }
      }
      final got = (marks is List ? marks.length : 0) + (gone is List ? gone.length : 0);
      offset += got;
      if (got < 500) break;
    }
    if (next != null) _since = next;
  }

  static int _timeOf(Map<Object?, Object?> mark) => mark['time'] is int ? mark['time']! as int : 0;

  /// Those of [marks] saved [since] then, still to be read, and not come yet
  /// or saved again since they did, put in line, the first saved first.
  void _line(Object? marks, {required int since}) {
    if (marks is! List) return;
    final fresh = [
      for (final m in marks)
        if (m is Map && m['archived'] != true && _timeOf(m) >= since) m,
    ]..sort((a, b) => _timeOf(a).compareTo(_timeOf(b)));
    for (final m in fresh) {
      final k = Kept.of(m);
      if (k == null) continue;
      final came = _done[k.id];
      if (came == null || k.time > came) _queue.putIfAbsent(k.id, () => k);
    }
  }

  Future<void> _readQueue(LibraryStore store, bool again) async {
    final prefs = ListeningPrefs.loaded ?? ListeningPrefs.memory;
    final images = prefs.articleImages;
    final added = <LibraryEntry>[];
    final files = <PickedFile>[];
    final missed = <Kept>[];
    for (final k in [..._queue.values]) {
      if (k.tries >= _tries && !again) continue;
      if (account == null || RestoreGate.shut) break;
      try {
        final got = await _article(
          store,
          k,
          images: images != ArticleImages.off,
          mayDownload: images == ArticleImages.wifi ? _onWifi : null,
        );
        switch (got) {
          case SharedBook(:final entry, :final existing):
            // Saved again once finished: it is to be read again, not put away.
            if (!entry.finished) _here[k.id] = entry.id;
            _there[entry.id] = k.id;
            if (!existing) {
              for (final tag in k.tags) {
                await store.tagBooks({entry.id}, tag);
              }
              added.add(entry);
            }
          case SharedFile(:final file):
            files.add(file);
          case SharedCancelled():
        }
        _queue.remove(k.id);
        _done[k.id] = k.time;
      } on Object catch (e) {
        // Out of reach of everything: no fault of the article's.
        if (e is SocketException) {
          problem = friendlyError(e);
          break;
        }
        if (_queue.containsKey(k.id)) {
          final failed = _queue[k.id] = k.failed(_words(e));
          if (k.tries == 0) missed.add(failed);
        }
      }
      await _keep();
      notifyListeners();
    }
    if (added.isEmpty && files.isEmpty && missed.isEmpty) return;
    _arrivals.add((added: added, files: files, missed: missed));
    for (final e in added) {
      unawaited(ArticleMetadataJobs.instance.summariseNew(store, e));
    }
  }

  Future<SharedOutcome> _article(
    LibraryStore store,
    Kept k, {
    required bool images,
    Future<bool> Function()? mayDownload,
  }) async {
    final url = k.url;
    if (url != null) {
      return readKept(store, url,
          title: k.title, copy: () => _copy(k), downloadImages: images, mayDownloadImages: mayDownload,
          words: PhonePictureReader(store.root));
    }
    final page = await _copy(k);
    if (page == null) throw const ArticleProblem('Instapaper has no text of it to give.');
    final body = page.substring(page.indexOf('<article>') + 9, page.lastIndexOf('</article>'));
    return readShared(store, plainTextOf(parseHtml(body)),
        html: body, title: k.title, downloadImages: images, mayDownloadImages: mayDownload);
  }

  /// Instapaper's own text of [k], as a page; null when it has none.
  Future<String?> _copy(Kept k) async {
    try {
      final (got, _) = await _ask('bookmarks/${k.id}/parse');
      return copiedPage(got, title: k.title);
    } on SocketException {
      rethrow;
    } on Object {
      return null;
    }
  }

  static String _words(Object e) =>
      e is ArticleProblem ? e.message : (e is InstapaperProblem ? e.message : friendlyError(e));

  /// What [path] of its API answers, and the time there; with a [body], what
  /// it answers to being sent that. Throws [InstapaperProblem] when it is not
  /// an answer.
  Future<(Map<String, Object?>, int)> _ask(
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    String? token,
  }) async {
    final key = token ?? (await Secrets.of(_store!.root))[_key];
    if (key == null) throw const InstapaperProblem('Instapaper is not connected.', refused: true);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final at = _api.resolve(path).replace(queryParameters: query);
      final request = body == null ? await client.getUrl(at) : await client.postUrl(at);
      // The token goes to Instapaper alone, wherever it would send this.
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(const Duration(seconds: 60));
      // A little before, for what was saved as it answered.
      final asked = (response.headers.date ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000 - 5;
      final text = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 60));
      switch (response.statusCode) {
        case HttpStatus.ok:
          return (Map<String, Object?>.from(jsonDecode(text) as Map), asked);
        case HttpStatus.unauthorized:
          throw const InstapaperProblem('Instapaper does not know that token. Make a new one and paste it here.',
              refused: true, status: HttpStatus.unauthorized);
        case HttpStatus.forbidden:
          throw const InstapaperProblem(
              'Instapaper would not allow that. The token must be one for your own account.',
              refused: true, status: HttpStatus.forbidden);
        case HttpStatus.tooManyRequests:
          throw const InstapaperProblem('Instapaper is busy. It is asked again next time.', status: HttpStatus.tooManyRequests);
        case final status:
          throw InstapaperProblem('Instapaper answered with an error ($status).', status: status);
      }
    } finally {
      client.close(force: true);
    }
  }
}

/// Instapaper's text of an article ([parsed], its answer) as a page the
/// article reader takes; null when there is none.
@visibleForTesting
String? copiedPage(Map<String, Object?> parsed, {String? title}) {
  final about = parsed['metadata'] is Map ? parsed['metadata']! as Map : const <String, Object?>{};
  final content = parsed['content'];
  final body = content is Map ? content['body'] : null;
  if (body is! String || body.trim().isEmpty) return null;
  final author = about['author'];
  final published = about['pubtime'];
  String meta(String name, Object? value) => value is String && value.trim().isNotEmpty
      ? '<meta property="$name" content="${escapeHtml(value.trim()).replaceAll('"', '&quot;')}">'
      : '';
  final called = about['title'] is String ? about['title'] as String : title;
  return '<!DOCTYPE html><html><head><meta charset="utf-8">${meta('og:title', called)}${meta('og:image', about['thumbnail'])}'
      '${meta('author', author is Map ? author['name'] : author)}'
      '${published is int ? meta('article:published_time', DateTime.fromMillisecondsSinceEpoch(published * 1000, isUtc: true).toIso8601String()) : ''}'
      '</head><body><article>$body</article></body></html>';
}
