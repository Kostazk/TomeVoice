// Articles saved to Instapaper come to the library: what is new since it was
// connected, each once, from its own page or from Instapaper's copy. Both are
// a local server here.
//
// No test binding here: with one, every HttpClient answers 400.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/instapaper.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/safe_file.dart';

import 'article_pages.dart';

const _token = 'a-token-of-a-test';

class _Site {
  late HttpServer server;
  final asked = <Uri>[];

  /// What is saved there, as its API gives it.
  var marks = <Map<String, Object?>>[];
  var gone = <int>[];

  /// Those moved to the archive from here.
  final archived = <int>[];

  /// Its own text of some, by id.
  final copies = <int, String>{};
  var token = _token;

  /// Highlighted from here: which article, what and the note; and how many
  /// more it takes this month.
  final lit = <(int, String, String?)>[];
  var room = 5;

  String get base => 'http://127.0.0.1:${server.port}';
  Uri get api => Uri.parse('$base/api/2/');

  Map<String, Object?> save(int id, String? path, {String? title, List<String> tags = const [], bool archived = false, int ago = 0}) {
    final mark = <String, Object?>{
      'id': id,
      'url': path == null ? null : '$base$path',
      'title': title,
      'time': DateTime.now().millisecondsSinceEpoch ~/ 1000 - ago,
      'archived': archived,
      'tags': [
        for (final t in tags) {'id': t.length, 'name': t},
      ],
      'category': path == null ? 1 : 0,
    };
    marks.add(mark);
    return mark;
  }

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      asked.add(req.uri);
      final res = req.response;
      final path = req.uri.path;
      void json(Object? value) {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(value));
      }

      if (path.startsWith('/api/2/')) {
        if (req.headers.value('authorization') != 'Bearer $token') {
          res.statusCode = 401;
          json({'error': {'code': 401, 'message': 'Authentication failed'}});
        } else if (path == '/api/2/me') {
          json({'id': 42, 'username': 'reader@example.com', 'premium': false});
        } else if (path == '/api/2/bookmarks') {
          final limit = int.parse(req.uri.queryParameters['limit']!);
          final offset = int.parse(req.uri.queryParameters['offset'] ?? '0');
          json({
            'bookmarks': marks.reversed.skip(offset).take(limit).toList(),
            if (req.uri.queryParameters.containsKey('since')) 'deleted_ids': gone,
            'total': marks.length,
          });
        } else if (path.endsWith('/move')) {
          final id = int.parse(req.uri.pathSegments[3]);
          final body = jsonDecode(await utf8.decoder.bind(req).join());
          if (req.method != 'POST' || (body as Map)['section'] != 'archive' || !marks.any((m) => m['id'] == id)) {
            res.statusCode = 400;
            json({'error': {'code': 400, 'message': 'Invalid or missing bookmark_id'}});
          } else {
            archived.add(id);
            json(marks.firstWhere((m) => m['id'] == id)..['archived'] = true);
          }
        } else if (path.endsWith('/highlights')) {
          final id = int.parse(req.uri.pathSegments[3]);
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
          final text = body['text'] as String;
          if (lit.any((l) => l.$1 == id && l.$2 == text)) {
            res.statusCode = 400;
            json({'error': {'code': 400, 'message': 'Duplicate highlight'}});
          } else if (room == 0) {
            res.statusCode = 403;
            json({'error': {'code': 403, 'message': 'Non-subscribers are limited to 5 highlights per month'}});
          } else {
            room--;
            lit.add((id, text, body['note'] as String?));
            json({'id': lit.length, 'bookmark_id': id, 'text': text, 'position': 0, 'time': 0});
          }
        } else {
          final copy = copies[int.parse(req.uri.pathSegments[3])];
          if (copy == null) {
            res.statusCode = 400;
            json({'error': {'code': 400, 'message': 'Parsed content unavailable'}});
          } else {
            json({
              'metadata': {'title': 'As Instapaper has it', 'author': {'name': 'Jane Doe', 'url': null}, 'pubtime': 1705276800},
              'content': {'body': copy, 'images': <String>[], 'words': 200, 'paywalled': false},
            });
          }
        }
      } else if (path == '/news') {
        res.headers.contentType = ContentType.html;
        res.write(newsPage);
      } else if (path == '/medium') {
        res.headers.contentType = ContentType.html;
        res.write(mediumPage);
      } else {
        res.statusCode = path == '/shut' ? 403 : 404;
      }
      await res.close();
    });
  }
}

void main() {
  late Directory tmp;
  late LibraryStore store;
  late Instapaper paper;
  late _Site site;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tv_instapaper');
    store = LibraryStore(tmp);
    site = _Site();
    await site.start();
    paper = Instapaper.forTests(site.api);
  });

  tearDown(() async {
    await site.server.close(force: true);
    tmp.deleteSync(recursive: true);
  });

  Future<List<LibraryEntry>> books() => store.list(all: true);
  final long = [
    for (var i = 0; i < 8; i++)
      '<p>The harbour was rebuilt that year, stone by stone, and part $i of the wall took longer than anyone in the town had '
          'thought it would when the work began in the spring.</p>',
  ].join();

  test('what is saved after it was connected comes, once, with its tags', () async {
    site.save(1, '/medium', title: 'From before', ago: 86400);
    await paper.connect(store, ' $_token\n');
    expect((paper.account, paper.before), ('reader@example.com', 1));
    await paper.syncNow(store);
    expect(await books(), isEmpty, reason: 'only what is saved from now on');

    final came = <Arrivals>[];
    final sub = paper.arrivals.listen(came.add);
    addTearDown(sub.cancel);
    site.save(2, '/news', title: 'News', tags: ['Rice', 'To discuss']);
    site.save(3, '/medium', title: 'Read there already', archived: true);
    await paper.syncNow(store);
    final entry = (await books()).single;
    expect(entry.tags, ['Rice', 'To discuss']);
    await Future<void>.delayed(Duration.zero);
    expect(came.single.added.single.id, entry.id);
    expect(paper.problem, isNull);
    expect(paper.missed, isEmpty);

    await paper.syncNow(store);
    expect(await books(), hasLength(1));
    expect(site.asked.where((u) => u.path == '/news'), hasLength(1), reason: 'read once');

    // The app opened again: nothing is asked for afresh.
    final again = Instapaper.forTests(site.api);
    await again.syncNow(store);
    expect((again.account, (await books()).length), ('reader@example.com', 1));
    expect(File('${tmp.path}/instapaper.json').readAsStringSync(), isNot(contains(_token)));
  });

  test('changed while what was kept is still being read, it is not written over', () async {
    await paper.connect(store, _token);
    final again = Instapaper.forTests(site.api);
    unawaited(again.open(store));
    await again.highlightQuotes(store, on: false);
    final later = Instapaper.forTests(site.api);
    await later.open(store);
    expect((later.account, later.highlights), ('reader@example.com', false));
  });

  test('those from before come when they are asked for', () async {
    site
      ..save(1, '/medium', title: 'Older', ago: 90000)
      ..save(2, '/news', title: 'Newer', ago: 86400);
    await paper.connect(store, _token);
    await paper.bringEarlier(store, most: 1);
    expect((await books()).length, 1);
    expect(site.asked.map((u) => u.path), isNot(contains('/medium')));
    expect(paper.before, 1, reason: 'one more to ask for');
    await paper.bringEarlier(store, most: 1);
    expect(((await books()).length, paper.before), (2, 0));
  });

  test('what is finished here is archived there, once, for who asked for that', () async {
    await paper.connect(store, _token);
    site
      ..save(1, '/medium', title: 'One')
      ..save(2, '/news', title: 'Two');
    await paper.syncNow(store);
    final all = await books();
    expect(all, hasLength(2));
    await store.markFinished({all.first.id});
    await paper.syncNow(store);
    expect(site.archived, isEmpty, reason: 'nothing is changed there unasked');

    await paper.archiveFinished(store, on: true);
    expect(site.archived, hasLength(1));
    // Kept over a start, and not said twice.
    final again = Instapaper.forTests(site.api);
    await again.syncNow(store);
    expect((again.archives, site.archived.length), (true, 1));
    // One that is gone there is no trouble.
    await store.markFinished({for (final e in all) e.id});
    site
      ..marks = []
      ..gone = [];
    await again.syncNow(store);
    expect((again.problem, site.archived.length), (null, 1));
  });

  test('what is quoted here is highlighted there, as many a month as it takes', () async {
    MarkStore.instance.reset();
    addTearDown(MarkStore.instance.reset);
    await paper.connect(store, _token);
    site.save(7, '/news', title: 'News');
    await paper.syncNow(store);
    final entry = (await books()).single;
    Future<Mark> quote(String text, {String? note, String? book, MarkKind kind = MarkKind.quote}) => MarkStore.instance
        .add(bookId: book ?? entry.id, bookTitle: entry.title, kind: kind, at: ReadingCursor.zero, text: text, note: note);

    await quote('Rice came first. ', note: 'So it did.');
    await quote('Not from there.', book: '00000000000000c1');
    await quote('A place.', kind: MarkKind.bookmark);
    await paper.sendHighlights(store);
    expect(site.lit, [(7, 'Rice came first.', 'So it did.')]);
    await paper.syncNow(store);
    expect(site.lit, hasLength(1), reason: 'sent once');

    // Out of room: the rest wait for the next month, and are not asked about
    // at every look until then.
    site.room = 1;
    await quote('Second.');
    await quote('Third.');
    await quote('Fourth.');
    final december = DateTime.utc(2026, 12, 25);
    await paper.sendHighlights(store, now: december);
    expect([for (final l in site.lit) l.$2], ['Rice came first.', 'Second.']);
    expect((paper.waiting, paper.resting, paper.problem), (2, DateTime.utc(2027), null));
    final asked = site.asked.length;
    final again = Instapaper.forTests(site.api);
    await again.sendHighlights(store, now: december.add(const Duration(days: 2)));
    expect((site.asked.length, again.waiting), (asked, 2));

    site.room = 5;
    await again.sendHighlights(store, now: DateTime.utc(2027, 1, 1, 8));
    expect([for (final l in site.lit) l.$2], ['Rice came first.', 'Second.', 'Third.', 'Fourth.']);
    expect((again.waiting, again.resting), (0, null));

    // Not wanted: nothing is sent, nor what was made meanwhile once it is again.
    await again.highlightQuotes(store, on: false);
    await quote('Fifth.');
    await again.sendHighlights(store);
    await again.highlightQuotes(store, on: true);
    await again.sendHighlights(store);
    expect(site.lit, hasLength(4));
  });

  test('one removed here and saved there again comes again', () async {
    await paper.connect(store, _token);
    final mark = site.save(1, '/news', title: 'News');
    await paper.syncNow(store);
    await store.remove((await books()).single.id);
    await paper.syncNow(store);
    expect(await books(), isEmpty, reason: 'removed is removed');
    mark['time'] = (mark['time']! as int) + 60;
    await paper.syncNow(store);
    expect(await books(), hasLength(1));
  });

  test('one that cannot be read is said when it first fails, and only then', () async {
    final came = <Arrivals>[];
    final sub = paper.arrivals.listen(came.add);
    addTearDown(sub.cancel);
    await paper.connect(store, _token);
    site.save(2, '/missing', title: 'Gone');
    await paper.syncNow(store);
    await paper.syncNow(store);
    await Future<void>.delayed(Duration.zero);
    expect(came.single.missed.single.name, 'Gone');
    expect(came.single.added, isEmpty);
  });

  test('a page its site keeps shut is read from Instapaper’s copy, and one with neither is said', () async {
    await paper.connect(store, _token);
    site
      ..save(1, '/shut', title: 'Shut')
      ..save(2, '/missing', title: 'Gone')
      ..copies[1] = '$long<p><a href="https://other.example/plan">The plan</a> of the wall was kept.</p>';
    await paper.syncNow(store);
    final entry = (await books()).single;
    expect(entry.title, 'As Instapaper has it');
    final layout = await store.loadLayout(entry.id);
    expect(layout.units.map((u) => u.text).join(' '), contains('part 7 of the wall'));
    expect(paper.missed.single.name, 'Gone');
    expect(paper.missed.single.why, contains('404'));

    // Tried three times in all by itself, and again when asked to.
    int tried() => site.asked.where((u) => u.path == '/missing').length;
    for (var i = 0; i < 4; i++) {
      await paper.syncNow(store);
    }
    expect(tried(), 3);
    await paper.syncNow(store, again: true);
    expect(tried(), 4);
    await paper.dismiss(2);
    expect(paper.missed, isEmpty);
    await paper.syncNow(store, again: true);
    expect(tried(), 4);
  });

  test('what has no page of its own, an email, is read from the copy', () async {
    await paper.connect(store, _token);
    site
      ..save(5, null, title: 'The letter of the week')
      ..copies[5] = long;
    await paper.syncNow(store);
    final entry = (await books()).single;
    expect(entry.title, 'The letter of the week');
    expect(entry.source, isNot(SourceKind.comic));
  });

  test('one deleted there before it was read is not', () async {
    await paper.connect(store, _token);
    site.save(2, '/missing', title: 'Gone');
    await paper.syncNow(store);
    expect(paper.missed, hasLength(1));
    site
      ..marks = []
      ..gone = [2];
    await paper.syncNow(store);
    expect(paper.missed, isEmpty);
  });

  test('a token it does not know is said, and one no longer good asks nothing more', () async {
    await expectLater(paper.connect(store, 'another'), throwsA(isA<InstapaperProblem>().having((e) => e.refused, 'refused', isTrue)));
    await expectLater(paper.connect(store, 'two words'), throwsA(isA<InstapaperProblem>()));
    expect(paper.account, isNull);
    await paper.connect(store, _token);
    site
      ..token = 'changed there'
      ..save(2, '/news', title: 'News');
    await paper.syncNow(store);
    expect(paper.problem, contains('does not know that token'));
    expect(await books(), isEmpty);
    site.token = _token;
    await paper.syncNow(store);
    expect((paper.problem, (await books()).length), (null, 1), reason: 'nothing was missed meanwhile');

    await paper.disconnect(store);
    site.save(3, '/medium', title: 'Later');
    await paper.syncNow(store);
    expect(await books(), hasLength(1), reason: 'what came stays, and nothing more comes');
  });

  test('nothing is taken in while a backup is restored', () async {
    await paper.connect(store, _token);
    site.save(2, '/news', title: 'News');
    addTearDown(RestoreGate.open);
    await RestoreGate.close();
    await paper.syncNow(store);
    expect(site.asked.map((u) => u.path), isNot(contains('/news')));
    RestoreGate.open();
    await paper.syncNow(store);
    expect(await books(), hasLength(1));
  });
}
