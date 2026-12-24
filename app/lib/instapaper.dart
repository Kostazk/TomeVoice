// Articles saved to Instapaper, from a computer's browser say, come to the
// library by themselves: each time the app opens or comes back, Instapaper is
// asked what is new since the last time. It is asked in the reader's own
// name, with an access token they made on its site for their own account
// (https://www.instapaper.com/developers), kept with the app's passwords.
// Nothing there is changed.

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
import 'picture_words.dart';
import 'prefs.dart';
import 'safe_file.dart';
import 'secrets.dart';
import 'shared_text.dart';
import 'sources/net.dart' show friendlyError;
import 'speech_service.dart' show PickedFile;

/// Something saved there. [url] is null for what has no page of its own (an
/// email, a note); [tries] and [why] say how reading it here has gone.
class Kept {
  const Kept(this.id, {this.url, this.title, this.tags = const [], this.tries = 0, this.why});

  final int id;
  final Uri? url;
  final String? title;
  final List<String> tags;
  final int tries;
  final String? why;

  /// What it is called here until it is an article.
  String get name => title ?? url?.host ?? 'Untitled';

  Kept failed(String why) => Kept(id, url: url, title: title, tags: tags, tries: tries + 1, why: why);

  Map<String, Object?> toJson() => {
        'id': id,
        if (url != null) 'url': '$url',
        if (title != null) 'title': title,
        if (tags.isNotEmpty) 'tags': tags,
        if (tries > 0) 'tries': tries,
        if (why != null) 'why': why,
      };

  /// From the file here, or, its tags being objects, from Instapaper.
  static Kept? of(Object? raw) {
    if (raw is! Map || raw['id'] is! int) return null;
    final title = raw['title'], why = raw['why'], tags = raw['tags'], tries = raw['tries'];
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
      tries: tries is int ? tries : 0,
      why: why is String ? why : null,
    );
  }
}

/// What Instapaper said instead of an answer, in words for the reader.
class InstapaperProblem implements Exception {
  const InstapaperProblem(this.message, {this.refused = false});
  final String message;

  /// The token is not one it knows, or not any more.
  final bool refused;

  @override
  String toString() => message;
}

/// What one look there brought.
typedef Arrivals = ({List<LibraryEntry> added, List<PickedFile> files});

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
  Future<void>? _running;
  bool _read = false;

  /// Whose account it is, as Instapaper calls them; null with none.
  String? account;

  /// How many were there when it was connected; 0 once they were asked for.
  int before = 0;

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
  final _done = <int>{};

  /// Those that could not be read here.
  List<Kept> get missed => [for (final k in _queue.values) if (k.tries > 0) k];

  final _arrivals = StreamController<Arrivals>.broadcast();

  /// What has come, for the library to show (and its files to import).
  Stream<Arrivals> get arrivals => _arrivals.stream;

  File _file(LibraryStore store) => File('${store.root.path}/instapaper.json');

  Future<void> open(LibraryStore store) async {
    if (_read && identical(_store, store)) return;
    _store = store;
    _read = true;
    try {
      final raw = jsonDecode(await _file(store).readAsString()) as Map;
      final checkedAt = raw['checked'];
      account = raw['account'] as String?;
      before = raw['before'] as int? ?? 0;
      checked = checkedAt is int ? DateTime.fromMillisecondsSinceEpoch(checkedAt * 1000) : null;
      _from = raw['from'] as int? ?? 0;
      _since = raw['since'] as int? ?? 0;
      for (final e in raw['queue'] as List? ?? const []) {
        if (Kept.of(e) case final k?) _queue[k.id] = k;
      }
      _done.addAll((raw['done'] as List? ?? const []).whereType<int>());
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
    while (_done.length > 2000) {
      _done.remove(_done.first);
    }
    await writeSafely(
      _file(store),
      jsonEncode({
        'account': account,
        'before': before,
        if (checked case final at?) 'checked': at.millisecondsSinceEpoch ~/ 1000,
        'from': _from,
        'since': _since,
        'queue': [for (final k in _queue.values) k.toJson()],
        'done': [..._done],
      }),
    );
  }

  /// Look a moment after the app opens, and when it comes back.
  void start(LibraryStore store) {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    unawaited(open(store));
    Timer(const Duration(seconds: 5), () => unawaited(_look()));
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
    final (me, at) = await _get('me', token: t);
    final (home, _) = await _get('bookmarks', query: {'section': 'home', 'limit': '1'}, token: t);
    await (await Secrets.of(store.root)).set(_key, t);
    final name = me['username'];
    account = name is String && name.isNotEmpty ? name : 'your account';
    before = home['total'] as int? ?? 0;
    _from = _since = at;
    _queue.clear();
    _done.clear();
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
    _queue.clear();
    await _keep();
    notifyListeners();
  }

  /// The [most] saved last of those that were there before it was connected.
  Future<void> bringEarlier(LibraryStore store, {int most = 20}) async {
    await open(store);
    try {
      final (page, _) = await _get('bookmarks', query: {'section': 'home', 'limit': '$most'});
      _line(page['bookmarks'], since: 0);
      before = 0;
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
    if (_queue.remove(id) == null) return;
    _done.add(id);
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
    await _readQueue(store, again);
  }

  /// Everything changed since the last time: what is new goes in the queue.
  Future<void> _list() async {
    int? next;
    for (var offset = 0; offset < 10000;) {
      final (page, at) =
          await _get('bookmarks', query: {'since': '${_since < 1 ? 1 : _since}', 'limit': '500', 'offset': '$offset'});
      next ??= at;
      final marks = page['bookmarks'], gone = page['deleted_ids'];
      _line(marks, since: _from);
      if (gone is List) gone.forEach(_queue.remove);
      final got = (marks is List ? marks.length : 0) + (gone is List ? gone.length : 0);
      offset += got;
      if (got < 500) break;
    }
    if (next != null) _since = next;
  }

  /// Those of [marks] saved [since] then, still to be read and not come yet,
  /// put in line, the first saved first.
  void _line(Object? marks, {required int since}) {
    if (marks is! List) return;
    final fresh = [
      for (final m in marks)
        if (m is Map && m['archived'] != true && (m['time'] is int ? m['time'] as int : 0) >= since) m,
    ]..sort((a, b) => ((a['time'] as int?) ?? 0).compareTo((b['time'] as int?) ?? 0));
    for (final m in fresh) {
      if (Kept.of(m) case final k? when !_done.contains(k.id)) _queue.putIfAbsent(k.id, () => k);
    }
  }

  Future<void> _readQueue(LibraryStore store, bool again) async {
    final prefs = ListeningPrefs.loaded ?? ListeningPrefs.memory;
    final images = prefs.articleImages;
    final added = <LibraryEntry>[];
    final files = <PickedFile>[];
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
          case SharedBook(:final entry, existing: false):
            for (final tag in k.tags) {
              await store.tagBooks({entry.id}, tag);
            }
            added.add(entry);
          case SharedFile(:final file):
            files.add(file);
          case SharedBook() || SharedCancelled():
        }
        _queue.remove(k.id);
        _done.add(k.id);
      } on Object catch (e) {
        // Out of reach of everything: no fault of the article's.
        if (e is SocketException) {
          problem = friendlyError(e);
          break;
        }
        if (_queue.containsKey(k.id)) _queue[k.id] = k.failed(_words(e));
      }
      await _keep();
      notifyListeners();
    }
    if (added.isEmpty && files.isEmpty) return;
    _arrivals.add((added: added, files: files));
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
      final (got, _) = await _get('bookmarks/${k.id}/parse');
      return copiedPage(got, title: k.title);
    } on SocketException {
      rethrow;
    } on Object {
      return null;
    }
  }

  static String _words(Object e) =>
      e is ArticleProblem ? e.message : (e is InstapaperProblem ? e.message : friendlyError(e));

  /// What [path] of its API answers, and the time there. Throws
  /// [InstapaperProblem] when it is not an answer.
  Future<(Map<String, Object?>, int)> _get(String path, {Map<String, String>? query, String? token}) async {
    final key = token ?? (await Secrets.of(_store!.root))[_key];
    if (key == null) throw const InstapaperProblem('Instapaper is not connected.', refused: true);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(_api.resolve(path).replace(queryParameters: query));
      // The token goes to Instapaper alone, wherever it would send this.
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(const Duration(seconds: 60));
      // A little before, for what was saved as it answered.
      final at = (response.headers.date ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000 - 5;
      final text = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 60));
      switch (response.statusCode) {
        case HttpStatus.ok:
          return (Map<String, Object?>.from(jsonDecode(text) as Map), at);
        case HttpStatus.unauthorized:
          throw const InstapaperProblem('Instapaper does not know that token. Make a new one and paste it here.', refused: true);
        case HttpStatus.forbidden:
          throw const InstapaperProblem(
              'Instapaper would not allow that. The token must be one for your own account.', refused: true);
        case HttpStatus.tooManyRequests:
          throw const InstapaperProblem('Instapaper is busy. It is asked again next time.');
        case final status:
          throw InstapaperProblem('Instapaper answered with an error ($status).');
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
