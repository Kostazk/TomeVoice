// An article's words in another language: what is to be translated, and how
// the article is laid out by it.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/translated_text.dart';

const _page = '''
<html><body><h1>El molino</h1>
<p>El viejo molino está junto al río desde hace cien años. Nadie sabe quién lo levantó. Los niños juegan en su sombra.</p>
<h2>La rueda</h2>
<p>La rueda gira todavía cuando llueve, como cuenta <a href="https://site.test/ada">Ada Field</a> en <a href="https://site.test/libro">su libro</a>.</p>
<ul><li><a href="https://site.test/mapa">El mapa del valle</a></li><li>1887</li></ul>
<table><tr><th>Año</th><th>Sacos</th></tr><tr><td>1901</td><td>300</td></tr></table>
</body></html>''';

const _english = {
  'El viejo molino está junto al río desde hace cien años. Nadie sabe quién lo levantó. Los niños juegan en su sombra.':
      'The old mill has stood by the river for a hundred years, and nobody knows who built it. Children play in its shade.',
  'La rueda': 'The wheel',
  'La rueda gira todavía cuando llueve, como cuenta Ada Field en su libro.':
      'The wheel still turns when it rains, as Ada Field tells in her book.',
  'El mapa del valle': 'The map of the valley',
};

Book _mill() {
  final book = parseTextString(_page, id: 'mill', filename: 'mill.html', kind: SourceKind.html);
  return book.copyWith(metadata: book.metadata.copyWith(title: 'El molino', language: 'es'));
}

void main() {
  test('what is words is translated, each once; not a number, nor what a single piece is called', () {
    expect(textsToTranslate(_mill()), ['El molino', ..._english.keys, 'Año Sacos']);
  });

  test('what an article is in: by its letters, what its page says, or English by its small words', () {
    String? of(String text, [String? says]) =>
        languageOf(parseTextString('<p>$text</p>', id: 'a', filename: 'a.html', kind: SourceKind.html)
            .copyWith(metadata: BookMetadata(title: 'A', language: says)));
    const english = 'The old mill stood by the river, and it was the first of seven that were built for the town.';
    const spanish = 'El viejo molino estaba junto al río y fue el primero de los siete que se levantaron en el pueblo.';
    expect(languageOf(_mill()), 'es');
    expect([of(english, 'en-GB'), of(english), of(spanish, 'es'), of(spanish)], ['en', 'en', 'es', null]);
    expect(of('Ο παλιός μύλος στεκόταν δίπλα στο ποτάμι και ήταν ο πρώτος από τους επτά.', 'en'), 'el');
    expect(of('The mill.'), isNull, reason: 'next to nothing to translate');
  });

  test('one into Greek is read as Greek', () {
    const kept = ArticleTranslation(from: 'es', to: 'el', said: {'La rueda': 'Η ρόδα'});
    final greek = kept.over(_mill());
    expect(greek.metadata.language, 'el');
    expect([for (final b in greek.sections.first.blocks) if (b.text == 'Η ρόδα') b.language], ['el']);
    expect(kept.toJson()['to'], 'el');
  });

  test('the article is laid out in English, every paragraph at its place', () {
    const kept = ArticleTranslation(from: 'es', said: _english);
    final book = _mill(), english = kept.over(book);
    expect(english.metadata.language, 'en');
    expect(english.metadata.title, 'El molino', reason: 'it is still called that');
    expect(english.sections.length, book.sections.length);
    final before = [for (final s in book.sections) ...s.blocks], after = [for (final s in english.sections) ...s.blocks];
    expect([for (final b in after) b.id], [for (final b in before) b.id]);
    expect([for (final b in after) b.role], [for (final b in before) b.role]);
    expect([for (final b in after) b.look.toJson()], [for (final b in before) b.look.toJson()]);
    final mill = after.firstWhere((b) => b.text.startsWith('The old mill'));
    expect(mill.language, 'en');
    expect(mill.sentences.length, 2);
    expect(after.map((b) => b.text), contains('1887'), reason: 'what has no translation stands');
  });

  test('a link stays on a name, and on all of a paragraph; others are left to the original', () {
    final after = [
      for (final s in const ArticleTranslation(from: 'es', said: _english).over(_mill()).sections) ...s.blocks,
    ];
    final wheel = after.firstWhere((b) => b.text.startsWith('The wheel still'));
    expect([for (final l in wheel.links) (wheel.text.substring(l.start, l.end), l.href)], [('Ada Field', 'https://site.test/ada')]);
    final map = after.firstWhere((b) => b.text.startsWith('The map'));
    expect(map.text.substring(map.links.single.start, map.links.single.end), 'The map of the valley');
  });

  test('what is left is what has no translation, whichever way the article is laid out', () {
    const some = ArticleTranslation(from: 'es', said: {'La rueda': 'The wheel'});
    expect(some.left(_mill()), isNot(contains('La rueda')));
    expect(some.left(_mill()).length, _english.length + 1);
    const all = ArticleTranslation(from: 'es', said: {..._english, 'El molino': 'The mill', 'Año Sacos': 'Year Sacks'});
    expect(all.left(_mill()), isEmpty);
    expect(all.left(all.over(_mill())), isEmpty);
  });

  test('a place goes to the same paragraph, about as far into it', () {
    final book = _mill(), english = const ArticleTranslation(from: 'es', said: _english).over(book);
    final at = [
      for (final (i, b) in book.sections.first.blocks.indexed)
        if (b.sentences.length == 3) ReadingCursor(sectionIndex: 0, blockIndex: i, sentenceIndex: 2),
    ].single;
    final there = acrossTranslation(book, english, at);
    expect((there.blockIndex, there.sentenceIndex), (at.blockIndex, 1));
    expect(acrossTranslation(english, book, there).blockIndex, at.blockIndex);
    expect(acrossTranslation(book, english, ReadingCursor.zero).sentenceIndex, 0);
  });

  test('a sentence in English is found again in the words it came from', () {
    const kept = ArticleTranslation(from: 'es', said: _english);
    final text = _english.values.first;
    expect(kept.original(text), _english.keys.first);
    expect(kept.original(text, sentence: 1, sentences: 2), startsWith('Nadie sabe quién'));
    expect(kept.original('Nothing of the kind.'), isNull);
  });

  test('a few paragraphs are asked for together, and a long one in pieces', () {
    final long = List.filled(400, 'Una frase de diez palabras que no dice casi nada.').join(' ');
    final batches = translationBatches(['uno', 'dos', long, 'tres']);
    expect(batches.first.map((p) => p.text).take(2), ['uno', 'dos']);
    final pieces = [for (final b in batches) ...b.where((p) => p.of == long)];
    expect(pieces.length, greaterThan(1));
    expect(pieces.map((p) => p.text).join(' '), long);
    expect(pieces.every((p) => p.text.length <= 8000 && p.pieces == pieces.length), isTrue);
    expect(translationBatches([for (var i = 0; i < 60; i++) 'p$i']).map((b) => b.length), [25, 25, 10]);
    // Captions with no full stop from end to end.
    final run = List.filled(3000, 'palabra').join(' ');
    expect(translationBatches([run]).expand((b) => b).map((p) => p.text).join(' '), run);
  });
}
