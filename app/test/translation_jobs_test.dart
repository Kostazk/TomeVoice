// An article put into another language by DeepL: kept as it comes, gone on with after a
// stop, and read either way with its place and its quotes where they were.
// The server is one on this computer.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article_translations.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/relayout.dart';
import 'package:tomevoice_spike/translated_text.dart';

import 'support/deepl_server.dart';

/// Each paragraph in English, as its number says.
String _english(String text) {
  final n = RegExp(r'\d+').firstMatch(text)?[0];
  return 'Paragraph number $n says in English what it said before. It is about the old mill by the river.';
}

String _spanish(int n) => 'El párrafo $n cuenta cómo el viejo molino está junto al río desde hace muchos años. '
    'Nadie sabe quién lo levantó, pero todos lo quieren. Los niños juegan en su sombra.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The binding has every HttpClient answer 400.
  HttpOverrides.global = null;
  late Directory tmp;
  late DeepLTestServer server;
  late ArticleTranslations jobs;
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
      bytes: page(60),
      details: const BookMetadata(
          title: 'El molino', language: 'es', identifier: 'https://site.test/molino', publisher: 'Site', description: 'From Site'),
    );
    await store.attached;
    server = await DeepLTestServer.start()
      ..says = _english;
    final deepl = server.client();
    await deepl.connect(tmp, DeepLTestServer.key);
    jobs = ArticleTranslations(deepl);
  });

  tearDown(() async {
    await server.close();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  Future<List<String>> texts() async =>
      [for (final s in (await store.loadLayout(entry.id)).book.sections) for (final b in s.blocks) b.text];

  test('it is read in English once it is finished, and as it was written again when asked', () async {
    final before = await store.loadLayout(entry.id);
    final own = await texts();
    final at = before.units.firstWhere((u) => u.text.startsWith('Los niños') && u.blockIndex == 9);
    await store.saveCursor(entry.id, cursorOf(at), 0.4);
    await MarkStore.instance.add(
        bookId: entry.id, bookTitle: 'El molino', kind: MarkKind.quote, at: cursorOf(at), text: at.text);

    await jobs.translate(store, entry);
    expect(jobs.problemOf(entry.id), isNull);
    expect(jobs.isTranslating(entry.id), isFalse);
    expect(server.texts, own, reason: 'each paragraph once, and nothing besides');
    expect(server.asked.map((a) => a['context']).toSet(), {'El molino'});
    expect(store.translationOf(entry.id)!.waits, isTrue);
    expect(await texts(), own, reason: 'not under somebody reading it');

    store.readerOpened(entry.id);
    await takeTranslation(store, entry.id);
    expect(await texts(), own);
    store.readerClosed(entry.id);
    await takeTranslation(store, entry.id);
    expect(await texts(), [for (final t in own) _english(t)]);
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
    server.before = (given) async {
      if (given == 1) jobs.stop(entry.id);
    };
    await jobs.translate(store, entry);
    expect(jobs.isTranslating(entry.id), isFalse);
    expect(jobs.problemOf(entry.id), isNull);
    final had = server.texts.toList();
    expect(had.length, 50);
    final kept = store.translationOf(entry.id)!;
    expect((kept.said.length, kept.done), (50, false), reason: 'what was on its way is kept too');
    expect(await texts(), had + [for (var i = 51; i <= 60; i++) _spanish(i)]);

    await jobs.translate(store, entry);
    expect(server.texts.skip(50), [for (var i = 51; i <= 60; i++) _spanish(i)], reason: 'none asked for twice');
    expect(store.translationOf(entry.id)!.done, isTrue);
  });

  test('asked for in Greek too, the English is put aside, and is there again for nothing', () async {
    await jobs.translate(store, entry);
    await takeTranslation(store, entry.id);
    final own = [for (var i = 1; i <= 60; i++) _spanish(i)];
    final english = [for (final t in own) _english(t)];
    expect(await texts(), english);
    final paid = server.texts.length;

    server.says = (t) => 'Ελληνικά, ${RegExp(r'\d+').firstMatch(t)?[0]}.';
    await turnTranslation(store, entry.id, 'el');
    expect(await texts(), own, reason: 'as it was written, until the Greek is all there');
    expect((store.hasTranslation(entry.id, 'en'), store.hasTranslation(entry.id, 'el')), (true, false));
    await jobs.translate(store, entry, to: 'el');
    await takeTranslation(store, entry.id);
    expect((await texts()).first, 'Ελληνικά, 1.');
    expect((await store.list()).single.language, 'el');
    expect(server.asked.last['target_lang'], 'EL');
    expect(server.texts.skip(paid), own, reason: 'from what was written, not from the English');

    final all = server.asked.length;
    await turnTranslation(store, entry.id, 'en');
    await jobs.translate(store, entry);
    expect(store.translationOf(entry.id)!.waits, isTrue, reason: 'asked for, so it is to be shown');
    await takeTranslation(store, entry.id);
    expect(await texts(), english);
    expect(server.asked.length, all);
    expect((store.hasTranslation(entry.id, 'en'), store.hasTranslation(entry.id, 'el')), (true, true));
  });

  test('changed to Greek half way, it goes on in Greek, and what there was of the English is kept', () async {
    server.before = (given) async {
      if (given == 1) unawaited(jobs.translate(store, entry, to: 'el'));
    };
    await jobs.translate(store, entry);
    expect(jobs.isTranslating(entry.id), isFalse);
    expect((store.translationOf(entry.id)!.to, store.translationOf(entry.id)!.done), ('el', true));
    expect(ArticleTranslation.keptIn(store.bookDir(entry.id), aside: 'en')!.said.length, 50);
  });

  test('what DeepL will not do is said, and what there is of it kept', () async {
    server.before = (given) async => server.refusals.add((456, null));
    await jobs.translate(store, entry);
    expect(jobs.problemOf(entry.id), contains('used up'));
    expect(store.translationOf(entry.id)!.said.length, 25);
    server.before = null;
    await jobs.translate(store, entry);
    expect(jobs.problemOf(entry.id), isNull);
    expect(store.translationOf(entry.id)!.done, isTrue);
  });

  test('none is begun that this month has no characters for', () async {
    server.used = server.most - 100;
    await jobs.translate(store, entry);
    expect(jobs.problemOf(entry.id), allOf(contains('needs '), contains('has 100 left')));
    expect(server.asked, isEmpty);
    expect(store.translationOf(entry.id), isNull);
  });

  test('one after another, when more are asked for', () async {
    final other = await store.importMade(id: 'fedcba9876543210', name: 'Otro.html', bytes: page(3));
    final first = jobs.translate(store, entry);
    unawaited(jobs.translate(store, other));
    expect(jobs.phaseOf(other.id), contains('waits its turn'));
    await first;
    expect([for (final e in [entry, other]) store.translationOf(e.id)!.done], [true, true]);
  });

  test('what the model on the phone had begun is not gone on with; what it finished stands', () async {
    final file = File('${store.bookDir(entry.id)}/${ArticleTranslation.fileName}');
    Map<String, Object?> old({required bool done}) => {
          'from': 'es',
          'to': 'en',
          'done': done,
          'said': {_spanish(1): 'By the phone.'},
        };
    file.writeAsStringSync(jsonEncode(old(done: true)));
    expect(ArticleTranslation.keptIn(store.bookDir(entry.id))!.said.values, ['By the phone.']);
    file.writeAsStringSync(jsonEncode(old(done: false)));
    expect(ArticleTranslation.keptIn(store.bookDir(entry.id)), isNull);
    await jobs.translate(store, entry);
    expect(server.texts, contains(_spanish(1)));
    expect(ArticleTranslation.keptIn(store.bookDir(entry.id))!.said.values, isNot(contains('By the phone.')));
  });

  test('an article in English is put into Greek, and not into English', () async {
    final other = await store.importMade(
      id: 'fedcba9876543210',
      name: 'Mill.html',
      bytes: Uint8List.fromList(utf8.encode('<html lang="en"><body><p>${'The old mill has stood by the river for years. ' * 5}</p></body></html>')),
    );
    await jobs.translate(store, other);
    expect(jobs.problemOf(other.id), contains('in English'));
    expect(server.asked, isEmpty);
    expect(store.translationOf(other.id), isNull);
    await jobs.translate(store, other, to: 'el');
    expect(jobs.problemOf(other.id), isNull);
    expect(server.asked.single['source_lang'], 'EN');
    expect(store.hasTranslation(other.id, 'el'), isTrue);
  });
}
