// A summary the phone stopped (asleep, or closing the app for its memory)
// goes on from the part it was at, and is not given up as failed.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article_metadata.dart';
import 'package:tomevoice_spike/keep_alive.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/local_article_model.dart';
import 'package:tomevoice_spike/voice_first.dart';

/// Answers as the models would, noting the parts it was given; [before] is
/// run ahead of each answer for a part.
class _Model implements ArticleModelSession {
  _Model(this.read, this.before);
  final List<int> read;
  final Future<void> Function(int part) before;

  /// The answers to come, of the title and the summary, in place of the
  /// usual ones.
  final said = <({String title, String summary})>[];

  /// What it was asked for.
  final asked = <String>[];

  /// What it was given to read.
  final given = <String>[];

  @override
  Future<int> tokens(String text) async => countWords(text) * 3;

  @override
  Future<Map<String, dynamic>> complete(String system, String body, Map<String, Object?> schema, {int most = 384}) async {
    final asked = schema['properties']! as Map;
    if (!asked.containsKey('summary')) return {'tags': <String>['Science']};
    this.asked.add(system);
    given.add(body);
    if (said.isNotEmpty) {
      final (:title, :summary) = said.removeAt(0);
      return {'title': title, 'summary': summary, 'tags': <String>[]};
    }
    final part = int.tryParse(RegExp(r'\[Part (\d+)\]').firstMatch(body)?[1] ?? '');
    if (part != null) {
      await before(part);
      read.add(part);
    }
    return {
      'title': 'A title',
      'summary': part == null ? 'All of it.' : 'Part $part.',
      'tags': <String>[],
      if (asked.containsKey('headings')) 'headings': ['Heading $part'],
    };
  }

  @override
  Future<void> close() async {}
}

/// [model], saying when it is closed.
class _Shut implements ArticleModelSession {
  _Shut(this.model, this.closed);
  final _Model model;
  final void Function() closed;

  @override
  Future<int> tokens(String text) => model.tokens(text);

  @override
  Future<Map<String, dynamic>> complete(String system, String body, Map<String, Object?> schema, {int most = 384}) =>
      model.complete(system, body, schema, most: most);

  @override
  Future<void> close() async => closed();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late LibraryStore store;
  late LibraryEntry entry;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tv_sleep');
    store = LibraryStore(tmp);
    final page = [
      for (var p = 0; p < 26; p++)
        '<p>${[for (var s = 0; s < 10; s++) 'Paragraph $p sentence $s goes on for ten words here.'].join(' ')}</p>',
    ].join();
    entry = await store.importMade(
      id: '0123456789abcdef',
      name: 'Long.html',
      bytes: Uint8List.fromList(utf8.encode('<html><body>$page</body></html>')),
      details: const BookMetadata(
        title: 'A long article',
        identifier: 'https://site.test/long',
        publisher: 'Site',
        description: 'From Site',
      ),
    );
    await store.attached;
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 500 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ready(), isTrue);
  }

  Future<List<String>> chapters() async {
    final l = await store.loadLayout(entry.id);
    return [for (var c = 0; c < l.chapters.length; c++) l.chapterTitle(c)];
  }

  test('one whose model the phone stopped waits, and goes on when Anagnost is back', () async {
    final read = <int>[];
    var stopped = false;
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => _Model(read, (part) async {
          if (part == 3 && !stopped) {
            stopped = true;
            throw const LocalModelGone();
          }
        }));
    var over = false;
    unawaited(jobs.summarise(store, entry).then((_) => over = true));
    await until(() => stopped && jobs.activeId == null);
    expect(jobs.isWaiting(entry.id), isTrue);
    expect(jobs.failedId, isNull);
    expect(over, isFalse);

    await until(() {
      LongJobs.instance.cameToFront();
      return over;
    });
    expect(read, [1, 2, 3, 4], reason: 'none read twice');
    expect((await jobs.read(store, entry.id))!.summary, 'All of it.');
    expect(await chapters(), ['Heading 1', 'Heading 2', 'Heading 3', 'Heading 4']);
    expect(jobs.isWaiting(entry.id), isFalse);
    expect(File('${store.bookDir(entry.id)}/article-progress.json').existsSync(), isFalse);
  });

  test('one whose article is removed stops there, and the next is written', () async {
    final other = await store.importMade(
      id: 'fedcba9876543210',
      name: 'Other.html',
      bytes: Uint8List.fromList(utf8.encode('<html><body><p>${'Other words to read here. ' * 20}</p></body></html>')),
    );
    final read = <int>[];
    final closed = Completer<Never>();
    var shut = 0;
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => _Shut(_Model(read, (part) async {
          if (part == 2) await closed.future;
        }), () {
          shut++;
          // As the server does when it is closed on an answer.
          if (read.contains(1) && !closed.isCompleted) closed.completeError(StateError('Closed.'));
        }));
    var over = false;
    unawaited(jobs.summarise(store, entry).then((_) => over = true));
    await until(() => read.contains(1));
    // A change to another article stops nothing.
    await store.renameBook(other.id, 'Another');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(jobs.activeId, entry.id);
    unawaited(jobs.summarise(store, other));
    await store.remove(entry.id);
    await until(() => over);
    expect(read, [1], reason: 'no part read after it went');
    expect(shut, greaterThan(0));
    expect(jobs.failedId, isNull);
    expect(jobs.isWaiting(entry.id), isFalse);
    expect(await jobs.read(store, entry.id), isNull);
    expect((await jobs.read(store, other.id))!.summary, 'All of it.');
  });

  test('one the app was closed over goes on at the next start', () async {
    final read = <int>[];
    var at = 0;
    final closed = ArticleMetadataJobs.forTests(
        ({required bool tags}) async => _Model(read, (part) => (at = part) == 3 ? Completer<void>().future : Future.value()));
    unawaited(closed.summarise(store, entry));
    await until(() => at == 3);
    expect(read, [1, 2]);

    final next = ArticleMetadataJobs.forTests(({required bool tags}) async => _Model(read, (_) async {}));
    await next.resume(store);
    expect(read, [1, 2, 3, 4]);
    expect((await next.read(store, entry.id))!.summary, 'All of it.');
    expect(await chapters(), ['Heading 1', 'Heading 2', 'Heading 3', 'Heading 4']);
  });

  group('a name the article never gives', () {
    late LibraryEntry coward;
    late _Model model;
    late ArticleMetadataJobs jobs;

    setUp(() async {
      final words = List.filled(20, 'Ο δειλός κρύβεται πάντα από τη Βουλή και από όσους τον ρωτούν.').join(' ');
      coward = await store.importMade(
          id: 'fedcba9876543210', name: 'Ο δειλός.txt', bytes: Uint8List.fromList(utf8.encode('Ο δειλός\n\n$words')));
      await store.notePasted(coward.id);
      model = _Model([], (_) async {});
      jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => model);
    });

    Future<LibraryEntry> now() async => (await store.list()).firstWhere((e) => e.id == coward.id);

    test('is asked to be left out, and the next answer taken', () async {
      model.said.addAll([
        (title: 'Κριτική στον Μιχάλη Δειλό', summary: 'Ο συγγραφέας επικρίνει τον Μιχάλη Δειλό.'),
        (title: 'Ένας δειλός πρωθυπουργός', summary: 'Ο συγγραφέας επικρίνει έναν δειλό.'),
      ]);
      await jobs.summarise(store, coward);
      expect(model.asked, hasLength(2));
      expect(model.asked.last, contains('Μιχάλη Δειλό'));
      expect((await now()).title, 'Ένας δειλός πρωθυπουργός');
      expect((await jobs.read(store, coward.id))!.summary, 'Ο συγγραφέας επικρίνει έναν δειλό.');
    });

    test('said again, goes, and the article keeps its own title', () async {
      for (var i = 0; i < 2; i++) {
        model.said.add((
          title: 'Κριτική στον Μιχάλη Δειλό',
          summary: 'Ο συγγραφέας επικρίνει τον Μιχάλη Δειλό. Λέει ότι κρύβεται από τη Βουλή.',
        ));
      }
      await jobs.summarise(store, coward);
      expect((await now()).title, coward.title);
      expect((await jobs.read(store, coward.id))!.summary, 'Λέει ότι κρύβεται από τη Βουλή.');
    });

    test('from before names were looked for, is put right at the next start', () async {
      await jobs.save(store, coward.id,
          const ArticleDraft('Κριτική στον Μιχάλη Δειλό', 'Για τον Μιχάλη Δειλό.', ['Politics'], titled: true, checked: false));
      await store.renameBook(coward.id, 'Κριτική στον Μιχάλη Δειλό');
      await jobs.save(store, entry.id, const ArticleDraft('A title', 'All of it.', [], checked: false));
      await jobs.checkNames(store);
      expect((await now()).title, coward.title);
      expect((await jobs.read(store, entry.id))!.checked, isTrue);
      expect(jobs.isWaiting(entry.id), isFalse, reason: 'it named nobody');
      model.said.add((title: 'Ένας δειλός', summary: 'Για έναν δειλό.'));
      await jobs.resume(store);
      expect((await now()).title, 'Ένας δειλός');
      expect((await jobs.read(store, coward.id))!.summary, 'Για έναν δειλό.');
    });
  });

  test('tags from before the small model chose them are gone over once, unless changed by hand', () async {
    var asked = 0;
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async {
      asked++;
      return _Model([], (_) async {});
    });
    Future<List<String>> tags() async => (await store.index()).entries.firstWhere((e) => e.id == entry.id).tags;
    final shelves = {(await store.index()).entries.firstWhere((e) => e.id == entry.id).category!};

    // Summarised before, with no tags; then with some.
    for (final before in [<String>[], ['Economics']]) {
      asked = 0;
      await store.setTags(entry.id, before);
      await jobs.save(store, entry.id, ArticleDraft('A title', 'A summary.', before));
      await jobs.tagUntagged(store, shelves);
      expect(await tags(), ['Science']);
      expect((await jobs.read(store, entry.id))!.summary, 'A summary.');
      await jobs.tagUntagged(store, shelves);
      expect(asked, 1, reason: 'once');
    }

    asked = 0;
    await store.setTags(entry.id, ['Mine']);
    await jobs.save(store, entry.id, const ArticleDraft('A title', 'A summary.', ['Economics']));
    await jobs.tagUntagged(store, shelves);
    expect(await tags(), ['Mine']);
    expect(asked, 0);
  });

  test('a tag its reader took off does not come back with the next summary', () async {
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => _Model([], (_) async {}));
    Future<List<String>> tags() async => (await store.index()).entries.firstWhere((e) => e.id == entry.id).tags;
    await jobs.summarise(store, entry);
    expect(await tags(), ['Science']);
    await store.setTags(entry.id, ['Mine']);
    await jobs.summarise(store, entry);
    expect(await tags(), ['Mine']);
    await jobs.summarise(store, entry);
    expect(await tags(), ['Mine'], reason: 'nor the time after');
  });

  test('Stop on the notification stops those that wait as well', () async {
    final other = await store.importMade(
      id: 'fedcba9876543210',
      name: 'Other.html',
      bytes: Uint8List.fromList(utf8.encode('<html><body><p>${'Other words to read here. ' * 20}</p></body></html>')),
    );
    final read = <int>[];
    final closed = Completer<Never>();
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => _Shut(_Model(read, (part) async {
          if (part == 2 && !closed.isCompleted) await closed.future;
        }), () {
          if (read.contains(1) && !closed.isCompleted) closed.completeError(StateError('Closed.'));
        }));
    unawaited(jobs.summarise(store, entry));
    await until(() => read.contains(1));
    unawaited(jobs.summariseNew(store, other));
    await until(() => jobs.isWaiting(other.id));
    await LongJobs.instance.platformEvent('stop');
    await until(() => jobs.activeId == null);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(jobs.activeId, isNull);
    expect(jobs.failedId, isNull);
    expect(await jobs.read(store, other.id), isNull);
    expect(jobs.isWaiting(other.id), isTrue);

    // The next start, or one asked for, goes on with them.
    await jobs.resume(store);
    expect(jobs.isWaiting(other.id), isFalse);
    expect((await jobs.read(store, other.id))!.tags, ['Science']);
  });

  test('an article whose text has changed is summarised again, but for one its reader wrote', () async {
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => _Model([], (_) async {}));
    await jobs.save(store, entry.id, const ArticleDraft('T', 'Of the old text.', []));
    await jobs.summariseNew(store, entry);
    expect((await jobs.read(store, entry.id))!.summary, 'Of the old text.');
    await jobs.summariseNew(store, entry, again: true);
    expect((await jobs.read(store, entry.id))!.summary, 'All of it.');
    expect(await chapters(), hasLength(4), reason: 'and its parts are named');

    await jobs.save(store, entry.id, const ArticleDraft('T', 'In my words.', [], edited: true));
    await jobs.summariseNew(store, entry, again: true);
    final kept = (await jobs.read(store, entry.id))!;
    expect((kept.summary, kept.edited), ('In my words.', true));
  });

  test('why a model’s download ended is said in words', () {
    expect(modelDownloadProblem(const SocketException('Connection reset by peer', port: 443)),
        allOf(contains('The download stopped.'), contains('goes on from where it was'), isNot(contains('443'))));
    expect(modelDownloadProblem(const FileSystemException('write', 'a.part', OSError('No space left on device', 28))),
        contains('The phone is full'));
    expect(modelDownloadProblem(StateError('The model download is incomplete.')), 'The model download is incomplete.');
  });

  test('one that never gets further is let go, and says why', () async {
    var tries = 0;
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => _Model([], (_) async {
          tries++;
          throw const LocalModelGone();
        }));
    var over = false;
    unawaited(jobs.summarise(store, entry).then((_) => over = true));
    await until(() {
      LongJobs.instance.cameToFront();
      return over;
    });
    expect(tries, 3);
    expect(jobs.failedId, entry.id);
    expect(jobs.error, contains('stopped the model'));
    expect(jobs.isWaiting(entry.id), isFalse);
  });

  test('the words an article quotes are given to the model as quoted, in its parts too', () async {
    String said(int p) => [for (var s = 0; s < 10; s++) 'Paragraph $p sentence $s goes on for ten words here.'].join(' ');
    final page = [
      for (var p = 0; p < 26; p++) p.isOdd ? '<blockquote><p>${said(p)}</p></blockquote>' : '<p>${said(p)}</p>',
    ].join();
    final quoting = await store.importMade(
      id: 'fedcba9876543210',
      name: 'Quoting.html',
      bytes: Uint8List.fromList(utf8.encode('<html><body>$page</body></html>')),
      details: const BookMetadata(
        title: 'An article that quotes',
        identifier: 'https://site.test/quoting',
        publisher: 'Site',
        description: 'From Site',
      ),
    );
    final models = <_Model>[];
    final read = <int>[];
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async {
      models.add(_Model(read, (_) async {}));
      return models.last;
    });
    await jobs.summarise(store, quoting);
    expect(read, [1, 2, 3, 4], reason: 'in parts');
    final given = [for (final m in models) ...m.given].join('\n\n');
    for (var p = 0; p < 26; p++) {
      expect(given, contains('\n${p.isOdd ? 'Quoted: ' : ''}Paragraph $p sentence 0 '));
    }
  });

  test('nor is the time the model stands still for the voice', () async {
    const step = Duration(milliseconds: 20);
    Future<int> answer(int ms) => Future.delayed(Duration(milliseconds: ms), () => 7);
    final done = VoiceFirst.begin();
    final again = VoiceFirst.begin();
    Timer(const Duration(milliseconds: 200), done);
    Timer(const Duration(milliseconds: 250), again);
    expect(
        await withinAwake(answer(350), const Duration(milliseconds: 160), step: step, halted: () => VoiceFirst.making.value),
        7);
    expect(VoiceFirst.making.value, isFalse);
    done();
    expect(VoiceFirst.making.value, isFalse, reason: 'each says it is done once');
  });

  test('the time the app is frozen is not counted against an answer', () async {
    Future<int> answer(int ms) => Future.delayed(Duration(milliseconds: ms), () => 7);
    const step = Duration(milliseconds: 20);
    // Asleep for far longer than the limit, the answer coming soon after.
    final slept = withinAwake(answer(330), const Duration(milliseconds: 200), step: step);
    sleep(const Duration(milliseconds: 300));
    expect(await slept, 7);
    await expectLater(
        withinAwake(answer(2000), const Duration(milliseconds: 100), step: step), throwsA(isA<TimeoutException>()));
    await expectLater(
        withinAwake(Future<int>.error(const LocalModelGone()), const Duration(seconds: 1)), throwsA(isA<LocalModelGone>()));
  });
}
