// The words read out of a picture of a page, as paragraphs; and none out of
// a photograph or a chart.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ComicLine;
import 'package:tomevoice_spike/picture_text.dart';

/// Lines of a page 1000 wide, one under another, each 30 high.
List<ComicLine> page(List<String> lines, {double sure = 95, Set<int> after = const {}, Set<int> indented = const {}}) {
  var top = 100;
  return [
    for (final (i, t) in lines.indexed)
      () {
        if (after.contains(i)) top += 60;
        final l = ComicLine(t, left: indented.contains(i) ? 90 : 50, top: top, right: 50 + t.length * 18, bottom: top + 30, confidence: sure);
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
