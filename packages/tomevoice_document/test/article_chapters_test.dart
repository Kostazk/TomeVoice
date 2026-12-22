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

  test('a heading soon after another stays inside its chapter', () {
    final book = articleChapters(
        _page('${_words(400)}<h2>Second</h2>${_words(50)}<h3>Close by</h3>${_words(500)}<h2>Third</h2>${_words(400)}<h2>Notes</h2>${_words(20)}'));
    expect([for (final s in book.sections) s.title], ['The title', 'Second', 'Third']);
    expect(book.sections.expand((s) => s.blocks).where((b) => b.role == BlockRole.heading), hasLength(5));
  });
}
