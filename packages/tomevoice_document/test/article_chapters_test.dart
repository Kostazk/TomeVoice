import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

String _words(int n) => '<p>${List.filled(n ~/ 10, 'Ten plain words make up this one sentence of text.').join(' ')}</p>';

Book _page(String body) => parseTextString('<html><body><h1>The title</h1>$body</body></html>',
    id: 'a', filename: 'The title.html', kind: SourceKind.html);

void main() {
  test('a long page has its headings as chapters', () {
    final book = articleChapters(_page('${_words(400)}<h2>Second</h2>${_words(400)}<h3>Third</h3>${_words(500)}'));
    expect([for (final s in book.sections) s.title], ['The title', 'Second', 'Third']);
    expect([for (final t in book.toc) t.sectionIndex], [0, 1, 2]);
    expect(book.sections[1].blocks.first.text, 'Second');
    expect(ReadingLayout.build(book).chapters, hasLength(3));
    expect(articleChapters(book), same(book), reason: 'once');
  });

  test('a short one, or one with no headings, stays whole', () {
    for (final body in [
      '${_words(300)}<h2>Second</h2>${_words(300)}<h2>Third</h2>${_words(300)}',
      _words(3000),
    ]) {
      final book = _page(body);
      expect(articleChapters(book), same(book));
    }
  });

  test('one with no headings can be cut evenly, at paragraphs, and its parts named', () {
    final book = _page([for (var i = 0; i < 20; i++) '${_words(100)}<p>A short line.</p>'].join());
    final parts = articleParts(book);
    expect(parts, hasLength(4));
    final blocks = book.sections.single.blocks;
    for (final p in parts.skip(1)) {
      expect(countWords(blocks[p.block].text), greaterThan(25));
      expect(p.title, 'Ten plain words make up this…');
    }
    final texts = articlePartTexts(book, parts);
    for (final t in texts) {
      expect(countWords(t), inInclusiveRange(400, 650));
    }
    final named = [for (var i = 0; i < 4; i++) parts[i].called('Part $i')];
    final after = withArticleParts(book, [for (final p in named) ArticlePart.fromJson(p.toJson())]);
    expect([for (final t in after.toc) t.title], ['Part 0', 'Part 1', 'Part 2', 'Part 3']);
    expect(after.sections.expand((s) => s.blocks), hasLength(blocks.length));
    expect(ReadingLayout.build(after).units.map((u) => u.text), ReadingLayout.build(book).units.map((u) => u.text),
        reason: 'the names are not in the text');
    expect(withArticleParts(after, named), same(after), reason: 'once');
    expect(articleParts(after), isEmpty);
    // Read anew as another text: not cut where it no longer says the same.
    final other = _page('<p>Something else first.</p>${_words(3000)}');
    expect(withArticleParts(other, named), same(other));
  });

  test('the words of a part can be put another way, block by block', () {
    final book = _page([for (var i = 0; i < 20; i++) i.isOdd ? '<blockquote>${_words(100)}</blockquote>' : _words(100)].join());
    final parts = articleParts(book);
    final plain = articlePartTexts(book, parts).join('\n\n').split('\n\n');
    final put = articlePartTexts(book, parts, say: (b) => '${b.role.name}: ${b.text}').join('\n\n').split('\n\n');
    expect(put, hasLength(plain.length));
    expect(put.where((t) => t.startsWith('quote: ')), hasLength(10));
    expect([for (final t in put) t.substring(t.indexOf(': ') + 2)], plain);
  });

  test('a short article, or one with its own chapters, is not cut', () {
    expect(articleParts(_page(_words(900))), isEmpty);
    expect(articleParts(articleChapters(_page('${_words(400)}<h2>B</h2>${_words(400)}<h2>C</h2>${_words(500)}'))), isEmpty);
    expect(articleParts(_page(_words(3000))), isEmpty, reason: 'one paragraph');
  });

  test('a heading soon after another stays inside its chapter', () {
    final book = articleChapters(
        _page('${_words(400)}<h2>Second</h2>${_words(50)}<h3>Close by</h3>${_words(500)}<h2>Third</h2>${_words(400)}<h2>Notes</h2>${_words(20)}'));
    expect([for (final s in book.sections) s.title], ['The title', 'Second', 'Third']);
    expect(book.sections.expand((s) => s.blocks).where((b) => b.role == BlockRole.heading), hasLength(5));
  });
}
