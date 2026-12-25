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
    final book = _page([for (var i = 0; i < 26; i++) '${_words(100)}<p>A short line.</p>'].join());
    final parts = articleParts(book);
    expect(parts, hasLength(4));
    final blocks = book.sections.single.blocks;
    for (final p in parts.skip(1)) {
      expect(countWords(blocks[p.block].text), greaterThan(25));
      expect(p.title, 'Ten plain words make up this…');
    }
    final texts = articlePartTexts(book, parts);
    for (final t in texts) {
      expect(countWords(t), inInclusiveRange(550, 800));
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
    final book = _page([for (var i = 0; i < 26; i++) i.isOdd ? '<blockquote>${_words(100)}</blockquote>' : _words(100)].join());
    final parts = articleParts(book);
    final plain = articlePartTexts(book, parts).join('\n\n').split('\n\n');
    final put = articlePartTexts(book, parts, say: (b) => '${b.role.name}: ${b.text}').join('\n\n').split('\n\n');
    expect(put, hasLength(plain.length));
    expect(put.where((t) => t.startsWith('quote: ')), hasLength(13));
    expect([for (final t in put) t.substring(t.indexOf(': ') + 2)], plain);
  });

  test('a short article, or one with its own chapters, is not cut', () {
    expect(articleParts(_page(_words(900))), isEmpty);
    expect(articleParts(_page([for (var i = 0; i < 20; i++) _words(100)].join())), isEmpty, reason: 'eleven minutes');
    expect(articleParts(articleChapters(_page('${_words(400)}<h2>B</h2>${_words(400)}<h2>C</h2>${_words(500)}'))), isEmpty);
    expect(articleParts(_page(_words(3000))), isEmpty, reason: 'one paragraph');
  });

  test('one cut when it was not so long is whole again', () {
    final book = _page([for (var i = 0; i < 20; i++) '<p>Paragraph $i. ${List.filled(9, 'It goes on for ten words in every sentence here.').join(' ')}</p>'].join());
    ArticlePart part(int at, String name) {
      final text = book.sections.single.blocks[at].text;
      return ArticlePart(at, text.length <= 60 ? text : text.substring(0, 60), name);
    }

    final opening = [part(0, 'One'), part(8, 'Two'), part(15, 'Three')];
    final cut = withArticleParts(book, opening);
    expect(cut.sections, hasLength(3));
    final whole = withoutArticleParts(cut, opening);
    expect(whole.sections.single.blocks.map((b) => b.text), book.sections.single.blocks.map((b) => b.text));
    expect([for (final t in whole.toc) t.title], [book.metadata.title]);
    expect(withoutArticleParts(cut, [opening[0], opening[1], opening[2].called('Other')]), same(cut), reason: 'not those chapters');
    expect(withoutArticleParts(book, opening), same(book));
    final long = _page([for (var i = 0; i < 26; i++) _words(100)].join());
    final parted = withArticleParts(long, articleParts(long));
    expect(withoutArticleParts(parted, articleParts(long)), same(parted), reason: 'long enough');
  });

  test('a line with the date and the minutes heads nothing', () {
    for (final line in [
      '4 Dec 2025 - 12:03am 7 mins',
      '7 min read',
      'December 4, 2025 · 12 minute read',
      'Reading time: 5 minutes',
      '4 Δεκεμβρίου 2025, 5 λεπτά ανάγνωση',
    ]) {
      expect(isDateline(line), isTrue, reason: line);
    }
    for (final line in ['The last 5 minutes', 'December 2025', '30 minutes in May', 'Ten minutes', '15 mins that shook the world']) {
      expect(isDateline(line), isFalse, reason: line);
    }
    final book = articleChapters(
        _page('${_words(400)}<h2>Second</h2>${_words(400)}<h6>4 Dec 2025 - 12:03am 7 mins</h6>${_words(400)}<h2>Third</h2>${_words(400)}'));
    expect([for (final s in book.sections) s.title], ['The title', 'Second', 'Third']);
  });

  test('a line that is only a date is known in the languages articles come in', () {
    for (final line in [
      '4 Dec 2025 - 12:03am 7 mins', '5 min read', 'Lecture : 7 min', 'Lesezeit: 6 Minuten', 'Χρόνος ανάγνωσης: 4 λεπτά',
    ]) {
      expect(isDateline(line), isTrue, reason: line);
    }
    for (final line in ['5 minutes to midnight', 'Ten minutes later', '7 min from here']) {
      expect(isDateline(line), isFalse, reason: line);
    }
    final long = List.filled(30, 'word').join(' ');
    for (final line in [
      'December 22, 2026', '23 December 2026, 02:16 GMT', '[Sep. 17th, 2012|05:29 pm]', '2026-12-22', 'le 3 février 2026 à 10:15',
      'Mittwoch, 23. Dezember 2026, 14:30 Uhr', 'Τετάρτη 23 Δεκεμβρίου 2026, 14:30', '3 de marzo de 2026',
    ]) {
      expect(openingDates(['A headline', line, long]), {1}, reason: line);
      expect(openingDates([long, line, long]), isEmpty, reason: 'not as it opens');
    }
    for (final line in ['May 1968', '1917', '(September 1986)', 'The 4th of July, 2026', '9/11']) {
      expect(openingDates([line, long]), isEmpty, reason: line);
    }
    expect(openingDates(['3 March 2020', long, '4 March 2020', long]), isEmpty, reason: 'a diary');
  });

  test('a passage set as a heading starts no chapter', () {
    final passage = '${List.filled(24, 'said').join(' ')}.';
    final book = articleChapters(_page('${_words(700)}<h2>One</h2>${_words(300)}<h2>$passage</h2>${_words(300)}<h2>Two</h2>${_words(300)}'), article: true);
    expect([for (final t in book.toc.skip(1)) t.title], ['One', 'Two']);
  });

  test('what stood round an article is taken off one kept before', () {
    Block picture(String name, int w, int h, [String alt = '']) =>
        Block(id: name, role: BlockRole.figure, text: alt, sentences: const [], anchor: const OffsetAnchor(0, 0), image: name, imageWidth: w, imageHeight: h);
    final page = _page('<h6>4 Dec 2025 - 12:03am 7 mins</h6>${_words(100)}<p>More of it.</p>${_words(200)}<p>The last of it.</p>');
    final b = page.sections.single.blocks;
    Book kept(List<Block> blocks, {String? cover}) => page.copyWith(
          sections: [Section(id: 's0', index: 0, title: 'The title', blocks: blocks)],
          metadata: BookMetadata(title: 'The title', cover: cover),
        );
    final old = kept([b[0], picture('face', 96, 96, 'Ada Field'), ...b.skip(1), picture('large', 800, 500)], cover: 'face');
    final mended = mendArticle(old);
    expect([for (final x in mended.sections.single.blocks) x.image ?? x.text], [b[0].text, ...b.skip(2).map((x) => x.text), 'large']);
    expect(mended.metadata.cover, 'large');
    expect(mended.wordCount, page.wordCount - countWords(b[1].text));
    expect(mendArticle(mended), same(mended), reason: 'once');
    expect(mendArticle(kept([b[0], picture('face', 96, 96), ...b.skip(2)], cover: 'face')).metadata.cover, isNull);
    // A preview of the opening before the whole, as the page had it.
    String para(int i) => 'Paragraph $i has more than twenty words in it, so that it is long enough to be told from a caption or a name.';
    final twice = _page([for (final i in [0, 1, 0, 1, 2, 3]) '<p>${para(i)}</p>'].join());
    expect([for (final x in mendArticle(twice).sections.single.blocks.skip(1)) x.text], [for (var i = 0; i < 4; i++) para(i)]);
    // A picture of its own, however small, that is no face.
    final own = kept([b[0], picture('strip', 110, 40), ...b.skip(2)], cover: 'strip');
    expect(mendArticle(own), same(own));
  });

  test('a heading soon after another stays inside its chapter', () {
    final book = articleChapters(
        _page('${_words(400)}<h2>Second</h2>${_words(50)}<h3>Close by</h3>${_words(500)}<h2>Third</h2>${_words(400)}<h2>Notes</h2>${_words(20)}'));
    expect([for (final s in book.sections) s.title], ['The title', 'Second', 'Third']);
    expect(book.sections.expand((s) => s.blocks).where((b) => b.role == BlockRole.heading), hasLength(5));
  });
}
