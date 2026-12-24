// The words read out of a picture of a page, as paragraphs; and none out of
// a photograph or a chart.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ComicLine;
import 'package:tomevoice_spike/picture_text.dart';

/// Lines of a page 1000 wide, one under another, each 30 high.
List<ComicLine> page(List<String> lines, {double sure = 95, int gap = 8, Set<int> after = const {}, Set<int> indented = const {}}) {
  var top = 100;
  return [
    for (final (i, t) in lines.indexed)
      () {
        if (after.contains(i)) top += 60;
        final l = ComicLine(t, left: indented.contains(i) ? 90 : 50, top: top, right: 50 + t.length * 18, bottom: top + 30, confidence: sure, gap: gap);
        top += 42;
        return l;
      }(),
  ];
}

void main() {
  test('lines are joined, and words broken at their ends made whole', () {
    expect(
      pageTextOf(page([
        'The mill had stood by the river for four hun-',
        'dred years, and nobody in the village could',
        'say who had built it.',
      ]), width: 1000),
      ['The mill had stood by the river for four hundred years, and nobody in the village could say who had built it.'],
    );
  });

  test('a gap or an indent begins a paragraph, unless a sentence runs on', () {
    expect(
      pageTextOf(page([
        'The mill had stood by the river for longer.',
        'It turned in every season of the long year.',
        'Then the river moved, and it stood quite still',
        'for as long as anybody there could remember.',
      ], after: {1}, indented: {2}), width: 1000),
      hasLength(3),
    );
    expect(
      pageTextOf(page([
        'The mill had stood by the river for longer than',
        'anybody in the village could say for certain.',
      ], after: {1}), width: 1000),
      hasLength(1),
    );
  });

  test('the page’s own head is left out', () {
    final got = pageTextOf(page([
      '42 THE HISTORY OF MILLS',
      'The mill had stood by the river for longer than',
      'anybody in the village could say for certain.',
    ], after: {1}), width: 1000);
    expect(got.single, startsWith('The mill'));
  });

  test('what could not be read well is left to be looked at', () {
    const across = [
      '“... complete the “... better minimum',
      'northern railway standards in areas',
      'on to the coast important to people',
      'by the year’s end” who travel by train”',
    ];
    expect(pageTextOf(page(across, gap: 200), width: 1000), isEmpty, reason: 'two columns read as one');
    expect(pageTextOf(page(across, gap: 45), width: 1000), isNotEmpty, reason: 'the space after a bullet');
    expect(
      pageTextOf(page(['Put H = k*log(4B_q + 1) and choose a fixed 0 < a', 'so that g = O(log d) and t = d/g for every f in K']), width: 1000),
      isEmpty,
      reason: 'formulas',
    );
    expect(
      pageTextOf(page(['The mill hed stoad by tha rivar for longar than', 'anybady in tha villege could say for certein.'], sure: 65), width: 1000),
      isEmpty,
      reason: 'a blurred page',
    );
  });

  test('a menu or a poster has no passage to read', () {
    expect(
      pageTextOf(page(['PLAY THE GAME NOW', 'FIND A MATCH TODAY', 'READ THE FIELD MANUAL', 'CHANGE THE SETTINGS HERE'], after: {1, 2, 3}), width: 1000),
      isEmpty,
    );
  });

  test('letters that look alike, bullets and icons are put right', () {
    expect(
      pageTextOf(page([
        '+ When | look at it, |’m sure that Al systems and',
        'OpenAl have more to say of it than | have here.',
      ]), width: 1000),
      ['When I look at it, I’m sure that AI systems and OpenAI have more to say of it than I have here.'],
    );
    expect(
      pageTextOf(page([
        'My uncle Al Smith and his friend had the mill for',
        'thirty years, before they sold it to the village.',
      ]), width: 1000).single,
      startsWith('My uncle Al Smith'),
    );
    expect(
      pageTextOf(page([
        '© Posts v (@) am',
        'The mill had stood by the river for longer than',
        'anybody in the village could say for certain.',
      ], after: {1}), width: 1000).single,
      startsWith('The mill'),
    );
  });

  test('a word the page ends inside is left out', () {
    expect(
      pageTextOf(page([
        'The mill had stood by the river for longer than',
        'anybody in the village could say on princi-',
      ]), width: 1000).single,
      'The mill had stood by the river for longer than anybody in the village could say on …',
    );
  });

  test('how sure it has to be is asked for', () {
    final lines = page(['The mill had stood by the river for longer than', 'anybody in the village could say.'], sure: 74);
    expect(pageTextOf(lines, width: 1000), isEmpty);
    expect(pageTextOf(lines, width: 1000, sureFrom: 72), hasLength(1));
  });

  test('nothing is read off a photograph, a chart, or what is hardly made out', () {
    expect(pageTextOf(const [], width: 1000), isEmpty);
    expect(pageTextOf(page(['OLD MILL', 'OPEN DAILY']), width: 1000), isEmpty);
    expect(pageTextOf(page(['2019', 'Wheat', 'Barley 40%', 'Oats', 'Rye 12%', 'Mills open', 'Mills shut', 'Total']), width: 1000), isEmpty);
    expect(
      pageTextOf(page(['The mill had stood by the river for longer than', 'anybody in the village could say.'], sure: 30), width: 1000),
      isEmpty,
    );
  });
}
