import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:tomevoice_document/tomevoice_document.dart'
    show ParseException, UnsupportedDocumentException, titleFromFilename;

import 'article.dart' show ArticleProblem;
import 'article_browser.dart' show articleOnWifi;
import 'article_metadata.dart';
import 'library_store.dart';
import 'ocr.dart' show ScannedPdf;
import 'picture_words.dart';
import 'prefs.dart';
import 'reading_list.dart';
import 'safe_file.dart';
import 'shared_text.dart';
import 'sources/net.dart';
import 'speech_service.dart' show PickedFile;
import 'x_thread.dart' show xPostOf;

// The reader's reading lists: one address, of an OPML file that names some
// or of a single list, looked at as the app is opened. The last good copy of
// each is kept, for when there is no connection or its file is broken. None
// of it goes in the library by itself: the reader adds what they want.

/// One of the lists as it was last read.
class KeptList {
  KeptList(this.address, this.list, {this.body, this.etag, this.fresh = const {}, this.problem});

  final Uri address;
  final ReadingList list;

  /// Its file; null when it could not be read yet.
  final String? body;
  final String? etag;

  /// The ids of those that came since the reader last looked at it.
  final Set<String> fresh;

  /// Why it could not be read again, the last time.
  final String? problem;

  KeptList _but({Set<String>? fresh, String? Function()? problem}) => KeptList(address, list,
      body: body, etag: etag, fresh: fresh ?? this.fresh, problem: problem == null ? this.problem : problem());
}

/// Why an article is worth reading, from the list it was on.
typedef ReadingReason = ({String why, String list, Uri page});

/// How far one that is being added has come; with a [problem], it could not.
typedef Adding = ({bool now, String? problem});

typedef _Names = List<({Uri address, String title})>;

class ReadingLists extends ChangeNotifier {
  ReadingLists._()
      : _onWifi = articleOnWifi,
        _whole = wholeOf;

  @visibleForTesting
  ReadingLists.forTests({List<Uri> Function(Uri page)? whole})
      : _onWifi = (() async => true),
        _whole = whole ?? wholeOf;

  static final instance = ReadingLists._();

  /// Looked at again after this long, as the app comes to the front; sooner
  /// when it could not be.
  static const _often = Duration(hours: 3), _soonest = Duration(minutes: 10);

  /// After this long a site that would not let the app in is tried again.
  static const _shutFor = Duration(days: 30);

  final Future<bool> Function() _onWifi;
  final List<Uri> Function(Uri page) _whole;

  LibraryStore? _store;
  Future<void>? _opened;
  Future<void>? _running;
  AppLifecycleListener? _life;
  Timer? _soon;
  DateTime? _tried;

  /// Where they are; null with none.
  Uri? address;
  List<KeptList> lists = const [];

  /// When they were last read, and why not since.
  DateTime? checked;
  String? problem;

  /// Whether they are being asked for now.
  bool get busy => _running != null;

  /// The OPML file's, and the lists it named.
  String? _etag;
  _Names _names = const [];

  /// What was added from here, by its address: the id it has in the library,
  /// which a file's, or that of a page which led elsewhere, is not made from
  /// its address.
  final _added = <String, String>{};

  /// The pages and the sites that let only a browser in, and when they said so.
  final _shut = <String, DateTime>{};

  /// Which piece of which list an article of the library is, by its id.
  var _pieces = <String, (KeptList, ReadingPiece)>{};

  File _file(LibraryStore store) => File('${store.root.path}/reading_lists.json');

  /// What was kept of [store], read once.
  Future<void> open(LibraryStore store) {
    if (_opened case final had? when identical(_store, store)) return had;
    _store = store;
    return _opened = _open(store);
  }

  Future<void> _open(LibraryStore store) async {
    try {
      final raw = jsonDecode(await _file(store).readAsString()) as Map;
      address = Uri.parse(raw['address'] as String);
      checked = DateTime.tryParse('${raw['checked']}');
      _etag = raw['etag'] as String?;
      _names = [
        for (final n in (raw['names'] as List).cast<Map<Object?, Object?>>())
          (address: Uri.parse(n['address']! as String), title: n['title']! as String),
      ];
      if (raw['added'] case final Map<Object?, Object?> added) {
        _added.addAll({
          for (final MapEntry(:key, :value) in added.entries)
            if (value is String) '$key': value,
        });
      }
      if (raw['shut'] case final Map<Object?, Object?> shut) {
        for (final MapEntry(:key, :value) in shut.entries) {
          if (DateTime.tryParse('$value') case final then?) _shut['$key'] = then;
        }
      }
      lists = [
        for (final l in (raw['lists'] as List).whereType<Map<Object?, Object?>>())
          if (_kept(l) case final kept?) kept,
      ];
    } on Object {
      // None yet.
    }
    _index();
    notifyListeners();
  }

  static KeptList? _kept(Map<Object?, Object?> raw) {
    try {
      final at = Uri.parse(raw['address']! as String);
      final body = raw['body']! as String;
      return KeptList(at, readingFile(body, at) as ReadingList,
          body: body, etag: raw['etag'] as String?, fresh: {...(raw['fresh'] as List? ?? const []).whereType<String>()});
    } on Object {
      return null;
    }
  }

  Future<void> _keep() async {
    final store = _store;
    if (store == null || store.readOnly || RestoreGate.shut) return;
    while (_added.length > 5000) {
      _added.remove(_added.keys.first);
    }
    _shut.removeWhere((_, then) => !_lately(then));
    await writeSafely(
      _file(store),
      jsonEncode({
        if (address case final at?) 'address': '$at',
        if (checked case final at?) 'checked': at.toIso8601String(),
        if (_etag case final tag?) 'etag': tag,
        'names': [
          for (final n in _names) {'address': '${n.address}', 'title': n.title},
        ],
        'lists': [
          for (final l in lists)
            if (l.body case final body?)
              {
                'address': '${l.address}',
                if (l.etag case final tag?) 'etag': tag,
                if (l.fresh.isNotEmpty) 'fresh': [...l.fresh],
                'body': body,
              },
        ],
        'added': _added,
        if (_shut.isNotEmpty) 'shut': {for (final MapEntry(:key, :value) in _shut.entries) key: value.toIso8601String()},
      }),
    );
  }

  void _index() {
    _pieces = {
      for (final l in lists.reversed)
        for (final p in l.list.pieces) entryIdOf(p): (l, p),
    };
  }

  /// Look a moment after the app opens, and when it comes back.
  void start(LibraryStore store) {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    unawaited(open(store));
    void soon(Duration after) {
      _soon?.cancel();
      _soon = Timer(after, () => unawaited(_look()));
    }

    soon(const Duration(seconds: 6));
    _life ??= AppLifecycleListener(onResume: () => soon(const Duration(seconds: 3)));
  }

  Future<void> _look() async {
    final store = _store;
    if (store == null || address == null) return;
    bool since(DateTime? then, Duration d) => then == null || DateTime.now().difference(then).abs() >= d;
    if (since(checked, _often) && since(_tried, _soonest)) await refresh(store);
  }

  /// Read the lists at [words], an address, from now on, in place of any
  /// others. Throws [ListProblem].
  Future<void> connect(LibraryStore store, String words) async {
    await open(store);
    var s = words.trim();
    if (s.isEmpty) throw const ListProblem('Paste the address of a list, or of a file of them.');
    if (!s.contains('://')) s = 'https://$s';
    final at = Uri.tryParse(s);
    if (at == null || s.contains(RegExp(r'\s')) || !Net.isWebAddress(s) || !(at.host.contains('.') || at.hasPort)) {
      throw const ListProblem('That does not look like an address.');
    }
    final (names: names, etag: etag, lists: got) = await _gather(at);
    if (got.every((l) => l.body == null)) throw ListProblem(got.first.problem ?? 'The lists could not be read.');
    if (RestoreGate.shut) throw const ListProblem('A backup is being restored. Try again when it has finished.');
    address = at;
    _names = names;
    _etag = etag;
    lists = got;
    checked = _tried = DateTime.now();
    problem = null;
    _index();
    await _keep();
    notifyListeners();
  }

  /// Forget them. What was added from them stays.
  Future<void> disconnect(LibraryStore store) async {
    await open(store);
    stop();
    address = null;
    lists = const [];
    _names = const [];
    _etag = null;
    checked = null;
    problem = null;
    _index();
    await _keep();
    notifyListeners();
  }

  /// Ask what is new. Never throws: [problem], or a list's own, says what
  /// went wrong, and what was read before stays.
  Future<void> refresh(LibraryStore store) => _running ??= _refresh(store).whenComplete(() {
        _running = null;
        notifyListeners();
      });

  Future<void> _refresh(LibraryStore store) async {
    await open(store);
    final at = address;
    if (at == null || store.readOnly || RestoreGate.shut) return;
    notifyListeners();
    _tried = DateTime.now();
    try {
      final (names: names, etag: etag, lists: got) = await _gather(at, again: true);
      if (address != at) return;
      // Those the reader looked at meanwhile have been looked at.
      final seen = {
        for (final l in lists)
          l.address: {
            for (final p in l.list.pieces)
              if (!l.fresh.contains(p.id)) p.id,
          },
      };
      _names = names;
      _etag = etag;
      lists = [
        for (final l in got) l._but(fresh: l.fresh.difference(seen[l.address] ?? const {})),
      ];
      problem = null;
      checked = DateTime.now();
      _index();
    } on Object catch (e) {
      if (address != at) return;
      problem = words(e);
    }
    await _keep();
  }

  /// The lists at [at] as they are now. [again]: against those there are, to
  /// tell what is new; what has not changed is not sent again. Throws when
  /// [at] itself cannot be read.
  Future<({_Names names, String? etag, List<KeptList> lists})> _gather(Uri at, {bool again = false}) async {
    final had = {if (again) for (final l in lists) l.address: l};
    var names = again ? _names : const <({Uri address, String title})>[];
    // One list by itself, not a file that names some.
    final alone = names.length == 1 && names.single.address == at ? had[at] : null;
    var tag = alone?.etag ?? (again ? _etag : null);
    final got = await _ask(at, tag);
    if (got == null) {
      if (alone != null) return (names: names, etag: null, lists: [alone._but(problem: () => null)]);
    } else {
      tag = got.etag;
      switch (readingFile(got.body, got.url)) {
        case ReadingList():
          return (
            names: [(address: at, title: '')],
            etag: null,
            lists: [_read(got.body, at, got.etag, had[at], known: again)],
          );
        case ReadingIndex(lists: final named):
          names = named;
      }
    }
    return (
      names: names,
      etag: tag,
      lists: await Future.wait([
        for (final n in names)
          () async {
            final kept = had[n.address];
            try {
              final got = await _ask(n.address, kept?.etag);
              return got == null ? kept!._but(problem: () => null) : _read(got.body, n.address, got.etag, kept, known: again);
            } on Object catch (e) {
              return kept?._but(problem: () => words(e)) ??
                  KeptList(n.address, ReadingList(title: n.title), problem: words(e));
            }
          }(),
      ]),
    );
  }

  /// [body] as the list at [at]: what is not in the copy [had] of it is new,
  /// and so is all of one there was none of, when others are [known].
  KeptList _read(String body, Uri at, String? etag, KeptList? had, {required bool known}) {
    final file = readingFile(body, at);
    if (file is! ReadingList) throw const ListProblem('That is a file of lists inside another, which is not read.');
    final before = had?.body == null ? null : {for (final p in had!.list.pieces) p.id};
    return KeptList(at, file, body: body, etag: etag, fresh: {
      if (before != null || known)
        for (final p in file.pieces)
          if ((had?.fresh.contains(p.id) ?? false) || !(before?.contains(p.id) ?? false)) p.id,
    });
  }

  /// The file at [at]; null when it is still the one marked [etag].
  Future<({String body, Uri url, String? etag})?> _ask(Uri at, String? etag) async {
    final res = await Net.instance.request(
      '$at',
      headers: {
        'accept': 'application/feed+json,application/json,text/x-opml,application/xml;q=0.9,*/*;q=0.5',
        if (etag != null) 'if-none-match': etag,
      },
      partition: 'reading lists',
      maxBytes: 8 << 20,
    );
    if (res.status == HttpStatus.notModified && etag != null) return null;
    if (res.status == HttpStatus.notFound || res.status == HttpStatus.gone) {
      throw ListProblem('There is nothing at that address (error ${res.status}).');
    }
    if (!res.ok) throw ListProblem('The site answered with an error (${res.status}).');
    return (body: await res.decode(), url: Uri.parse(res.url), etag: res.headers['etag']);
  }

  /// What went wrong, for the reader.
  static String words(Object e) => switch (e) {
        ListProblem(:final message) => message,
        ArticleProblem(:final message) => message,
        ParseException(:final message) => message,
        UnsupportedDocumentException(:final message) => message,
        _ => friendlyError(e),
      };

  /// What is new on them, in a line to say so, and which has it; null when
  /// nothing is.
  ({String title, String about, Uri list})? get news {
    final with_ = [for (final l in lists) if (l.fresh.isNotEmpty) l];
    if (with_.isEmpty) return null;
    final count = with_.fold(0, (n, l) => n + l.fresh.length);
    final pieces = count == 1 ? '1 new piece' : '$count new pieces';
    if (with_.length > 1) {
      return (title: 'New on your reading lists', about: '$pieces, on ${with_.length} of them', list: with_.first.address);
    }
    final l = with_.single;
    if (count > 1 && count == l.list.pieces.length) {
      return (title: l.list.title, about: 'A new reading list · $count pieces', list: l.address);
    }
    final where = [
      for (final s in l.list.sections)
        if (s.title.isNotEmpty && s.pieces.any((p) => l.fresh.contains(p.id))) s.title,
    ];
    return where.length == 1
        ? (title: where.single, about: '${l.list.title} · $pieces', list: l.address)
        : (title: l.list.title, about: pieces, list: l.address);
  }

  /// What is new on the list at [at], or on every one, has been looked at.
  Future<void> seen([Uri? at]) async {
    bool isOf(KeptList l) => l.fresh.isNotEmpty && (at == null || l.address == at);
    if (!lists.any(isOf)) return;
    lists = [for (final l in lists) isOf(l) ? l._but(fresh: const {}) : l];
    _index();
    notifyListeners();
    await _keep();
  }

  // ------------------------------------------------------------ adding

  final _line = <(KeptList, ReadingPiece)>[];
  final _adding = <String, Adding>{};
  bool _working = false;

  /// How far [piece] has come; null when it is not being added.
  Adding? adding(ReadingPiece piece) => _adding[normalUrl(piece.url)];

  /// The id [piece] has in the library, if it is there.
  String entryIdOf(ReadingPiece piece) => _added[normalUrl(piece.url)] ?? articleIdOf(piece.url);

  static bool _lately(DateTime then) => DateTime.now().difference(then).abs() < _shutFor;

  /// Whether the page of [piece], or its whole site, let only a browser in
  /// when it was last tried.
  bool onlyInBrowser(ReadingPiece piece) =>
      [_shut[normalUrl(piece.url)], _shut[piece.site]].nonNulls.any(_lately);

  /// Put [pieces], of [list], in the library one after another, each read
  /// from its own page. What could not be says why where it is on the list.
  Future<void> add(LibraryStore store, KeptList list, Iterable<ReadingPiece> pieces) async {
    for (final p in pieces) {
      final at = normalUrl(p.url);
      if (_adding[at] case (now: _, problem: null)) continue;
      _adding[at] = (now: false, problem: null);
      _line.add((list, p));
    }
    notifyListeners();
    if (_working) return;
    _working = true;
    try {
      while (_line.isNotEmpty) {
        final (of, p) = _line.removeAt(0);
        await _add(store, of, p);
      }
    } finally {
      _working = false;
    }
  }

  /// Leave out those whose turn has not come.
  void stop() {
    _line.clear();
    _adding.removeWhere((_, a) => !a.now && a.problem == null);
    notifyListeners();
  }

  /// Put [piece], of [list], in the library from its page as the reader sees
  /// it in the app's own [browser], for a site that lets nothing else in. They
  /// look over what was found there first ([preview]).
  Future<void> addSeen(LibraryStore store, KeptList list, ReadingPiece piece,
          {required ArticlePreview preview, required ArticleBrowser browser}) =>
      _add(store, list, piece, preview: preview, browser: browser);

  Future<void> _add(LibraryStore store, KeptList of, ReadingPiece p, {ArticlePreview? preview, ArticleBrowser? browser}) async {
    final at = normalUrl(p.url);
    if (_adding[at]?.now ?? false) return;
    _adding[at] = (now: true, problem: null);
    notifyListeners();
    try {
      final got = await _wordsOf(store, p, preview, browser);
      final (entry, had) = switch (got) {
        SharedBook(:final entry, :final existing) => (entry, existing),
        SharedFile(:final file) => (await _import(store, file, p), false),
        SharedCancelled() => (null, false),
      };
      if (entry == null) {
        // Thought better of, in the browser.
        _adding.remove(at);
        notifyListeners();
        return;
      }
      if (browser == null) {
        _shut
          ..remove(at)
          ..remove(p.site);
      }
      _added[at] = entry.id;
      _pieces[entry.id] = (of, p);
      if (p.why.isNotEmpty) await _note(store, entry.id, _reason(of, p));
      _adding.remove(at);
      await _keep();
      if (!had) unawaited(ArticleMetadataJobs.instance.summariseNew(store, entry));
    } on Object catch (e) {
      if (e is ArticleProblem && e.browse && browser == null && xPostOf(p.url) == null) {
        // It is offered from the app's own browser from now on.
        _adding.remove(at);
        _shut[at] = DateTime.now();
        // A page may lead to another's site (a DOI does): that one is not its.
        if (e.shut case final host? when bareHost(host) == p.site) _shut[p.site] = DateTime.now();
        await _keep();
      } else {
        _adding[at] = (now: false, problem: words(e));
      }
    }
    notifyListeners();
  }

  /// The page of [p], or the whole of the paper it is about.
  Future<SharedOutcome> _wordsOf(LibraryStore store, ReadingPiece p, ArticlePreview? preview, ArticleBrowser? browser) async {
    final prefs = ListeningPrefs.loaded ?? ListeningPrefs.memory;
    final images = prefs.articleImages;
    final whole = _whole(p.url);
    final places = browser == null ? whole : [whole.first];
    for (final (i, place) in places.indexed) {
      if (place.host == 'arxiv.org') await _arxivTurn();
      try {
        return await readKept(
          store,
          place,
          title: p.title,
          downloadImages: images != ArticleImages.off,
          mayDownloadImages: images == ArticleImages.wifi ? _onWifi : null,
          words: PhonePictureReader(store.root),
          preview: preview,
          browser: browser,
        );
      } on ArticleProblem catch (e) {
        // There is no such page of every paper; the file there is.
        if (e.browse || i == places.length - 1) rethrow;
      }
    }
    throw const ListProblem('It is not known where to read it.');
  }

  DateTime? _arxivAsked;

  /// arXiv asks programs to leave three seconds between one page and the next.
  Future<void> _arxivTurn() async {
    const apart = Duration(seconds: 3);
    if (_arxivAsked case final last?) {
      final gone = DateTime.now().difference(last).abs();
      if (gone < apart) await Future<void>.delayed(apart - gone);
    }
    _arxivAsked = DateTime.now();
  }

  /// The file a piece's address led to, a PDF most often, as a book.
  static Future<LibraryEntry> _import(LibraryStore store, PickedFile file, ReadingPiece p) async {
    try {
      final entry = await store.importFile(file);
      // Many a PDF has no title but its file's name, which says nothing.
      return entry.title == titleFromFilename(file.name) && entry.ownTitle == null
          ? await store.renameBook(entry.id, p.title) ?? entry
          : entry;
    } on ScannedPdf {
      await LibraryStore.dropIncoming(File(file.path));
      throw const ListProblem('It is a scan: pictures of pages. Open it in your browser and share it to Anagnost, '
          'which can then read the words in them.');
    }
  }

  // ------------------------------------------------------------ why

  static File _reasonFile(LibraryStore store, String id) => File('${store.bookDir(id)}/why.json');

  static ReadingReason _reason(KeptList of, ReadingPiece p) => (why: p.why, list: of.list.title, page: p.url);

  /// Kept beside the article, as the list may let go of it.
  static Future<void> _note(LibraryStore store, String id, ReadingReason r) async {
    if (store.readOnly || RestoreGate.shut) return;
    await writeSafely(_reasonFile(store, id), jsonEncode({'why': r.why, 'list': r.list, 'page': '${r.page}'}));
  }

  /// Why article [id] is on one of the lists; null when it is on none. One
  /// that came another way (shared from the browser) is known by its address.
  ReadingReason? reasonOf(LibraryStore store, String id) {
    try {
      final note = _reasonFile(store, id);
      if (note.existsSync()) {
        final raw = jsonDecode(note.readAsStringSync()) as Map;
        return (why: raw['why'] as String, list: raw['list'] as String, page: Uri.parse(raw['page'] as String));
      }
    } on Object {
      // As if there were none.
    }
    final (KeptList, ReadingPiece)? on = _pieces[id];
    if (on == null || on.$2.why.isEmpty) return null;
    final reason = _reason(on.$1, on.$2);
    unawaited(_note(store, id, reason).catchError((Object _) {}));
    return reason;
  }
}
