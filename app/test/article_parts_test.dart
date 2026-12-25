// A long article with no headings gets its chapters from the names written
// for its parts with its summary: never under a reader open on it, and with
// its place and bookmarks at their words.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article_metadata.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/relayout.dart';

void main() {
  late Directory tmp;
  late LibraryStore store;
  late LibraryEntry entry;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tv_parts');
    store = LibraryStore(tmp);
    final page = StringBuffer('<html><body>');
    for (var p = 0; p < 26; p++) {
      page.write('<p>${[for (var s = 0; s < 10; s++) 'Paragraph $p sentence $s goes on for ten words here.'].join(' ')}</p>');
    }
    page.write('</body></html>');
    entry = await store.importMade(
      id: '0123456789abcdef',
      name: 'Long.html',
      bytes: Uint8List.fromList(utf8.encode('$page')),
      details: const BookMetadata(
        title: 'A long article',
        identifier: 'https://site.test/long',
        publisher: 'Site',
        description: 'From Site',
      ),
    );
    await store.attached;
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  int unitOf(ReadingLayout l, String opens) => l.units.indexWhere((u) => u.text.startsWith(opens));

  test('named, its place and bookmarks stay at their words', () async {
    final before = await store.loadLayout(entry.id);
    expect(before.chapters, hasLength(1));
    final parts = articleParts(before.book, article: isArticleBook(before.book));
    expect(parts, hasLength(4));

    final at = unitOf(before, 'Paragraph 13 sentence 4');
    await store.saveCursor(entry.id, cursorOf(before.units[at]), 0.6, where: before.chapterTitle(0), layout: before);
    final mark = unitOf(before, 'Paragraph 22 sentence 2');
    await MarkStore.instance.add(
      bookId: entry.id,
      bookTitle: entry.title,
      kind: MarkKind.bookmark,
      at: cursorOf(before.units[mark]),
      text: before.units[mark].text,
      chapter: before.chapterTitle(0),
    );

    // Not while a reader is open on it.
    store.readerOpened(entry.id);
    await store.keepArticleParts(entry.id, headedParts(parts, ['One', 'Two', 'Three', 'Four']));
    expect(store.hasArticleParts(entry.id), isTrue);
    await takeArticleParts(store, entry.id);
    expect((await store.loadLayout(entry.id)).chapters, hasLength(1));
    expect(store.isOutdated(entry.id, before), isFalse);
    store.readerClosed(entry.id);

    await takeArticleParts(store, entry.id);
    expect(store.isOutdated(entry.id, before), isTrue);
    final after = await store.loadLayout(entry.id);
    expect(store.isOutdated(entry.id, after), isFalse);
    expect([for (var c = 0; c < after.chapters.length; c++) after.chapterTitle(c)], ['One', 'Two', 'Three', 'Four']);
    expect(after.units.map((u) => u.text), before.units.map((u) => u.text));

    final place = after.unitForCursor(await store.cursorFor(entry.id), saved: true);
    expect(after.units[place].text, startsWith('Paragraph 13 sentence 4'));
    final shown = (await store.list()).firstWhere((e) => e.id == entry.id);
    expect(shown.where, 'Three');
    final m = MarkStore.instance.forBook(entry.id).single;
    expect(after.units[unitAtCursor(after.units, m.at)].text, startsWith('Paragraph 22 sentence 2'));
    expect(m.chapter, 'Four');

    // Kept, and not asked for again; read anew from its file, still there.
    expect(store.articlePartsWait(entry.id), isFalse);
    final file = File('${store.bookDir(entry.id)}/parsed.json');
    file.writeAsStringSync(jsonEncode({...jsonDecode(file.readAsStringSync()) as Map, 'v': 1}));
    final anew = await LibraryStore(tmp).loadLayout(entry.id);
    expect(anew.chapters, hasLength(4));
    expect(anew.chapterTitle(1), 'Two');
  });

  test('one cut when it was not long enough for it is whole again, its place kept', () async {
    final words = [for (var s = 0; s < 10; s++) 'sentence $s goes on for ten words here.'];
    final short = await store.importMade(
      id: 'fedcba9876543210',
      name: 'Short.html',
      bytes: Uint8List.fromList(utf8.encode('<html><body>'
          '${[for (var p = 0; p < 18; p++) '<p>${[for (final w in words) 'Paragraph $p $w'].join(' ')}</p>'].join()}</body></html>')),
      details: const BookMetadata(
        title: 'A shorter article',
        identifier: 'https://site.test/short',
        publisher: 'Site',
        description: 'From Site',
      ),
    );
    final whole = await store.loadLayout(short.id);
    expect(articleParts(whole.book, article: true), isEmpty);
    // As an earlier build left it: cut, by names kept beside it.
    final blocks = whole.book.sections.single.blocks;
    final parts = [
      for (final (at, name) in const [(0, 'One'), (6, 'Two'), (12, 'Three')]) ArticlePart(at, blocks[at].text.substring(0, 60), name),
    ];
    final cut = withArticleParts(whole.book, parts);
    expect(cut.sections, hasLength(3));
    final dir = store.bookDir(short.id);
    final file = File('$dir/parsed.json');
    file.writeAsStringSync(jsonEncode({...jsonDecode(file.readAsStringSync()) as Map, 'book': cut.toJson()}));
    File('$dir/article-parts.json')
        .writeAsStringSync(jsonEncode({'used': true, 'parts': [for (final p in parts) p.toJson()]}));
    final was = ReadingLayout.build(cut, displayOnly: true);
    final at = unitOf(was, 'Paragraph 14 sentence 3');
    File('$dir/cursor.json').writeAsStringSync(jsonEncode({'cursor': cursorOf(was.units[at]).toJson(), 'progress': 0.8}));

    final again = LibraryStore(tmp);
    final now = await again.loadLayout(short.id);
    expect(now.chapters, hasLength(1));
    expect(now.units.map((u) => u.text), whole.units.map((u) => u.text));
    expect(again.hasArticleParts(short.id), isFalse);
    final place = now.unitForCursor(await again.cursorFor(short.id), saved: true);
    expect(now.units[place].text, startsWith('Paragraph 14 sentence 3'));
  });

  test('pasted words are told from a page read from its link', () async {
    expect(store.isPasted(entry), isFalse);
    await store.notePasted(entry.id);
    expect(store.isPasted(entry), isTrue);
  });

  test('the names fit until the text changes under them', () async {
    final before = await store.loadLayout(entry.id);
    final parts = articleParts(before.book, article: true);
    expect(store.articlePartsFit(entry.id, before), isFalse, reason: 'none yet');
    await store.keepArticleParts(entry.id, headedParts(parts, ['One', 'Two', 'Three', 'Four']));
    expect(store.articlePartsFit(entry.id, before), isTrue, reason: 'waiting');
    await store.nameArticleParts(entry.id);
    expect(store.articlePartsFit(entry.id, await store.loadLayout(entry.id)), isTrue);
    expect(store.articlePartsFit(entry.id, before), isFalse, reason: 'as one whose text they no longer meet');
  });

  test('words pasted with no look of their own can have chapters too', () async {
    final text = [
      for (var p = 0; p < 26; p++) [for (var s = 0; s < 10; s++) 'Paragraph $p sentence $s goes on for ten words here.'].join(' '),
    ].join('\n\n');
    final pasted = await store.importMade(id: 'fedcba9876543210', name: 'Pasted.txt', bytes: Uint8List.fromList(utf8.encode(text)));
    await store.notePasted(pasted.id);
    expect(store.isArticle(pasted), isTrue);
    final book = (await store.loadLayout(pasted.id)).book;
    expect(book.source, SourceKind.text);
    expect(articleParts(book), isEmpty, reason: 'a book of plain text has its own chapters, or none');
    final parts = articleParts(book, article: true);
    expect(parts, hasLength(4));
    await store.keepArticleParts(pasted.id, headedParts(parts, ['One', 'Two', 'Three', 'Four']));
    await store.nameArticleParts(pasted.id);
    final named = await store.loadLayout(pasted.id);
    expect([for (var c = 0; c < named.chapters.length; c++) named.chapterTitle(c)], ['One', 'Two', 'Three', 'Four']);
  });

  test('a heading that is empty or said before leaves the first words', () {
    const parts = [
      ArticlePart(0, 'a', 'First words…'),
      ArticlePart(3, 'b', 'Second words…'),
      ArticlePart(6, 'c', 'Third words…'),
      ArticlePart(9, 'd', 'Fourth words…'),
    ];
    expect([for (final p in headedParts(parts, ['The  mirror.', 'Museums', 'the “Mirror”', ' '])) p.title],
        ['The mirror', 'Museums', 'Third words…', 'Fourth words…']);
    expect(headedParts(parts, ['Only one']), isEmpty);
  });

  test('the headings are asked for with the summary, one for each part', () {
    final schema = articleMetadataSchema(const ['History'], parts: 3);
    final headings = (schema['properties'] as Map)['headings'] as Map;
    expect((headings['minItems'], headings['maxItems']), (3, 3));
    expect(schema['required'], contains('headings'));
    expect((articleMetadataSchema(const [])['properties'] as Map).keys, isNot(contains('headings')));
    final prompt = articleHeadingsPrompt(4, 6, ['One', 'Two', 'Three']);
    expect(prompt, contains('[Part 4] to [Part 6]'));
    expect(prompt, contains('these 3 parts'));
    expect(prompt, contains('One; Two; Three'));
    final draft = ArticleDraft.fromJson({'title': 'T', 'summary': 'S.', 'tags': <String>[], 'headings': ['A', 'B']});
    expect(draft.headings, ['A', 'B']);
    expect(draft.toJson().keys, isNot(contains('headings')));
  });
}
