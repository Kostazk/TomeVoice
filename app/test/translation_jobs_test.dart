// An article put into English by the model on the phone: kept as it goes, gone
// on with after a stop, making way for what was just added, and read either
// way with its place and its quotes where they were.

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
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/relayout.dart';
import 'package:tomevoice_spike/translated_text.dart';

/// Says each paragraph in English, as "In English" and its number.
class _Model implements ArticleModelSession {
  _Model({this.before});

  /// Awaited before each answer, with how many it gave.
  final Future<void> Function(int given)? before;
  final asked = <String>[];
  var _given = 0;

  /// Paragraphs it only says again when asked for with others.
  bool Function(String text) echoes = (_) => false;

  static String english(String text) {
    final n = RegExp(r'\d+').firstMatch(text)?[0];
    return 'Paragraph number $n says in English what it said before. It is about the old mill by the river.';
  }

  @override
  Future<int> tokens(String text) async => countWords(text) * 2;

  @override
  Future<Map<String, dynamic>> complete(String system, String body, Map<String, Object?> schema, {int most = 384}) async {
    final wanted = schema['properties']! as Map;
    if (wanted.containsKey('tags')) return {'tags': <String>[], 'title': 'A title', 'summary': 'A summary.'};
    expect(system, contains('from Spanish into English'));
    await before?.call(_given++);
    asked.add(body);
    final paragraphs = body.split('\n\n');
    return {
      'paragraphs': [
        for (final p in paragraphs)
          paragraphs.length > 1 && echoes(p) ? p.replaceFirst(RegExp(r'^\[\d+\] '), '') : english(p.replaceFirst(RegExp(r'^\[\d+\] '), '')),
      ],
    };
  }

  @override
  Future<void> close() async {}
}

String _spanish(int n) => 'El párrafo $n cuenta cómo el viejo molino está junto al río desde hace muchos años. '
    'Nadie sabe quién lo levantó, pero todos lo quieren. Los niños juegan en su sombra.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late LibraryStore store;
  late LibraryEntry entry;

  Uint8List page(int paragraphs) => Uint8List.fromList(utf8.encode(
      '<html lang="es"><body>${[for (var i = 1; i <= paragraphs; i++) '<p>${_spanish(i)}</p>'].join()}</body></html>'));

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tv_english');
    store = LibraryStore(tmp);
    entry = await store.importMade(
      id: '0123456789abcdef',
      name: 'Molino.html',
      bytes: page(24),
      details: const BookMetadata(
          title: 'El molino', language: 'es', identifier: 'https://site.test/molino', publisher: 'Site', description: 'From Site'),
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

  Future<List<String>> texts() async =>
      [for (final s in (await store.loadLayout(entry.id)).book.sections) for (final b in s.blocks) b.text];

  test('it is read in English once it is finished, and as it was written again when asked', () async {
    final model = _Model()..echoes = (p) => p.contains('párrafo 7 ');
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => model);
    final before = await store.loadLayout(entry.id);
    final own = await texts();
    final at = before.units.firstWhere((u) => u.text.startsWith('Los niños') && u.blockIndex == 9);
    await store.saveCursor(entry.id, cursorOf(at), 0.4);
    await MarkStore.instance.add(
        bookId: entry.id, bookTitle: 'El molino', kind: MarkKind.quote, at: cursorOf(at), text: at.text);

    await jobs.translate(store, entry);
    expect(jobs.failedId, isNull);
    expect(jobs.isTranslating(entry.id), isFalse);
    expect(model.asked.where((b) => b.contains('párrafo 7 ')).length, 2, reason: 'said again in Spanish: asked for by itself');
    expect(store.translationOf(entry.id)!.waits, isTrue);
    expect(await texts(), own, reason: 'not under somebody reading it');

    store.readerOpened(entry.id);
    await takeTranslation(store, entry.id);
    expect(await texts(), own);
    store.readerClosed(entry.id);
    await takeTranslation(store, entry.id);
    expect(await texts(), [for (final t in own) _Model.english(t)]);
    expect((await store.list()).single.language, 'en');
    expect(store.isOutdated(entry.id, before), isTrue);
    final there = await store.cursorFor(entry.id);
    expect((there.blockIndex, there.sentenceIndex), (9, 1));
    expect(MarkStore.instance.forBook(entry.id).single.at.blockIndex, 9);
    expect(MarkStore.instance.forBook(entry.id).single.text, at.text, reason: 'a quote says what was quoted');

    await readTranslated(store, entry.id, false);
    expect(await texts(), own);
    expect((await store.list()).single.language, 'es');
    expect((await store.cursorFor(entry.id)).blockIndex, 9);

    // The same after the app is closed: from what is kept beside it.
    await readTranslated(store, entry.id, true);
    final next = LibraryStore(tmp);
    expect((await next.loadLayout(entry.id)).book.sections.first.blocks.first.text, startsWith('Paragraph number 1 '));
  });

  test('one that is stopped goes on from where it was', () async {
    final first = _Model(before: (given) async => given == 2 ? throw const LocalModelGone() : null);
    final second = _Model();
    var opened = 0;
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => opened++ == 0 ? first : second);
    var over = false;
    unawaited(jobs.translate(store, entry).then((_) => over = true));
    await until(() => opened == 1 && jobs.activeId == null);
    expect(jobs.isTranslating(entry.id), isTrue);
    final said = store.translationOf(entry.id)!.said.length;
    expect(said, greaterThan(0));
    await until(() {
      LongJobs.instance.cameToFront();
      return over;
    });
    expect(second.asked.join(), isNot(contains('párrafo 1 ')), reason: 'none asked for twice');
    expect(store.translationOf(entry.id)!.done, isTrue);
  });

  test('one just added has its tags and summary first', () async {
    final hold = Completer<void>();
    final model = _Model(before: (given) => given == 1 ? hold.future : Future.value());
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => model);
    var over = false;
    unawaited(jobs.translate(store, entry).then((_) => over = true));
    await until(() => (store.translationOf(entry.id)?.said.length ?? 0) > 0);
    final other = await store.importMade(id: 'fedcba9876543210', name: 'Otro.html', bytes: page(3));
    unawaited(jobs.summarise(store, other));
    hold.complete();
    await until(() => over);
    expect((await jobs.read(store, other.id))!.summary, 'A summary.');
    expect(store.translationOf(entry.id)!.done, isTrue);
    expect(model.asked.length, translationBatches(textsToTranslate((await store.loadLayout(entry.id)).book)).length,
        reason: 'each few paragraphs once');
  });

  test('an article in English is not translated', () async {
    final other = await store.importMade(
      id: 'fedcba9876543210',
      name: 'Mill.html',
      bytes: Uint8List.fromList(utf8.encode('<html lang="en"><body><p>${'The old mill has stood by the river for years. ' * 5}</p></body></html>')),
    );
    final jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => _Model());
    await jobs.translate(store, other);
    expect(jobs.failedId, other.id);
    expect(jobs.error, contains('in English'));
    expect(store.translationOf(other.id), isNull);
  });
}
