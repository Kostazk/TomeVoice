import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/overview_shape.dart';

String _words(int n) => '${List.filled(n - 1, 'harbour').join(' ')} end.';

OverviewShape _shape(String text, [SourceKind kind = SourceKind.markdown]) =>
    OverviewShape.of(ReadingLayout.build(parseTextString(text, id: 'a', filename: 'a', kind: kind)));

void main() {
  test('each part takes its share of the length, from the top to the end', () {
    final s = _shape('${_words(100)}\n\n${_words(300)}\n\n${_words(100)}');
    // Its name, over the text, and the three.
    expect(s.marks, [OverviewMark.heading, OverviewMark.text, OverviewMark.text, OverviewMark.text]);
    expect(s.start(0), 0);
    expect(s.end(3), closeTo(1, 1e-9));
    expect(s.end(2) - s.start(2), greaterThan(2.5 * (s.end(1) - s.start(1))));
    expect(s.at(2, 0.5), closeTo(0.5, 0.05));
  });

  test('a place is found where it is said to be', () {
    final s = _shape([for (var i = 0; i < 40; i++) _words(20 + 7 * (i % 9))].join('\n\n'));
    for (final f in [0.0, 0.1, 0.333, 0.5, 0.87, 0.999]) {
      final (:item, :within) = s.find(f);
      expect(s.at(item, within), closeTo(f, 1e-9));
    }
    expect(s.find(1.4).item, s.length - 1);
    expect(s.find(-1).item, 0);
  });

  test('drawn in as many lines as there is room for, a paragraph ending short and a quote set in', () {
    final s = _shape('<p>${_words(200)}</p><blockquote><p>${_words(200)}</p></blockquote><p>${_words(200)}</p>', SourceKind.html);
    final lines = s.lines(60);
    expect(lines, hasLength(60));
    expect(lines.first.mark, OverviewMark.heading);
    expect(lines[4], (mark: OverviewMark.text, from: 0.0, to: 1.0));
    expect(lines.where((l) => l.mark == OverviewMark.quote).first.from, greaterThan(0));
    expect(lines.where((l) => l.mark == OverviewMark.text && l.to < 1), hasLength(lessThanOrEqualTo(2)));
    expect(s.lines(0), isEmpty);
  });

  test('a text with nothing in it has no shape', () {
    final s = _shape('');
    expect(s.length, 0);
    expect(s.find(0.5), (item: 0, within: 0.0));
    expect(s.at(0), 0);
    expect(s.lines(20), isEmpty);
  });
}
