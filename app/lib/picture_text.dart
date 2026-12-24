import 'package:tomevoice_document/tomevoice_document.dart' show ComicLine, countWords;

// The words in a picture of a page: a photographed or copied passage, as
// posts carry them. Tesseract gives the lines (ComicOcr.kt); here they are
// told from what it makes of a photograph, and joined into paragraphs.

/// The paragraphs in a picture [width] wide whose text was read as [lines];
/// none when it is not one of text: a photograph, or a chart, whose words
/// stand about it one or two together.
List<String> pageTextOf(List<ComicLine> lines, {required int width}) {
  final letter = RegExp(r'\p{L}', unicode: true);
  bool sure(ComicLine l) {
    final t = l.text.replaceAll(RegExp(r'\s'), '');
    if (t.isEmpty || l.confidence < 55) return false;
    final letters = letter.allMatches(t).length;
    // A line cut through by the picture's edge comes out as odd letters.
    final whole = RegExp(r'\p{L}{3,}', unicode: true).hasMatch(l.text);
    return letters * 10 >= t.length * 6 && (whole || l.confidence >= 85);
  }

  final kept = lines.where(sure).toList();
  final words = kept.fold<int>(0, (n, l) => n + countWords(l.text));
  if (words < 12) return const [];
  final perLine = [for (final l in kept) countWords(l.text)]..sort();
  if (perLine[perLine.length ~/ 2] < 4) return const [];

  final heights = [for (final l in kept) l.height]..sort();
  final height = heights[heights.length ~/ 2];
  final text = [
    for (var i = 0; i < kept.length; i++)
      if (!_runningHead(kept, i, height)) kept[i],
  ];
  if (text.isEmpty) return const [];
  final lefts = [for (final l in text) l.left]..sort();
  final margin = lefts[lefts.length ~/ 4];

  final out = <String>[];
  final para = StringBuffer();
  ComicLine? last;
  void close() {
    final p = _mended(para.toString());
    if (p.isNotEmpty) out.add(p);
    para.clear();
  }

  for (final l in text) {
    final before = last;
    if (before != null) {
      final ended = RegExp(r'[.?!…:][”"’»)*\d]*$').hasMatch(before.text.trim());
      final goesOn = RegExp(r'^[(“"‘«]?\p{Ll}', unicode: true).hasMatch(l.text.trim());
      final gap = l.top - before.bottom;
      final indented = l.left - margin > height * .5 && before.left - margin <= height * .5;
      final short = before.right < text.fold<int>(0, (n, x) => x.right > n ? x.right : n) - width * .12;
      if ((ended || !goesOn) && (gap > height * .9 || gap < -height * 3 || indented || (ended && short))) close();
    }
    if (para.isNotEmpty) para.write('\n');
    para.write(l.text.trim());
    last = l;
  }
  close();
  return out;
}

/// Whether line [i] is the page's own head or its number: a few words, with
/// a number at an end or in capitals, away from the text.
bool _runningHead(List<ComicLine> lines, int i, int height) {
  final l = lines[i];
  final t = l.text.trim();
  if (countWords(t) > 9) return false;
  final numbered = RegExp(r'^\d{1,4}\s|\s\d{1,4}$').hasMatch(t);
  final words = t.replaceAll(RegExp(r'[^\p{L}]', unicode: true), '');
  final capitals = words.length > 3 && words == words.toUpperCase() && words != words.toLowerCase();
  if (!numbered || !(capitals || i == 0 || i == lines.length - 1)) return false;
  bool away(int j) => j < 0 || j >= lines.length || (j < i ? l.top - lines[j].bottom : lines[j].top - l.bottom) > height * .7;
  return away(i - 1) && away(i + 1);
}

/// A paragraph's lines made one, the words broken at their ends whole again,
/// and what Tesseract makes of a raised note number left out.
String _mended(String lines) => lines
    .replaceAllMapped(RegExp(r'(\p{Ll})[-‐]\n(\p{Ll})', unicode: true), (m) => '${m[1]}${m[2]}')
    .replaceAll('\n', ' ')
    .replaceAll(RegExp(r'(?<=[.,;:?!’”"\)])[*°®][”"’“*°]*(?=\s|$)'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
