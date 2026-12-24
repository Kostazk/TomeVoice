import 'package:tomevoice_document/tomevoice_document.dart' show ComicLine, countWords;

// The words in a picture of a page: a photographed or copied passage, as
// posts carry them. Tesseract gives the lines (ComicOcr.kt); here they are
// told from what it makes of a photograph, and joined into paragraphs.

/// The paragraphs in a picture [width] wide whose text was read as [lines];
/// none when it is not one of text: a photograph, or a chart, whose words
/// stand about it one or two together. None either when it could not be read
/// well, as columns side by side, formulas and blurred pages cannot: it is
/// still there to be looked at, and nonsense is worse to hear than nothing.
/// [sureFrom] is how sure of a line Tesseract is where it has it right.
List<String> pageTextOf(List<ComicLine> lines, {required int width, double sureFrom = 78}) {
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
  final unsure = kept.where((l) => l.confidence < sureFrom).fold<int>(0, (n, l) => n + countWords(l.text));
  if (unsure * 20 > words * 7) return const [];
  // Lines that go on after a gap no space between words is as wide as.
  final long = kept.where((l) => l.text.length >= 20);
  final across = long.where((l) => l.gap * 5 > l.height * 11).length;
  if (across >= 2 && across * 4 >= long.length) return const [];
  final tokens = [for (final l in kept) ...l.text.replaceAll(_barForI, 'I').split(RegExp(r'\s+'))].where((t) => t.isNotEmpty && !_name.hasMatch(t));
  if (tokens.where(_formula.hasMatch).length * 25 > tokens.length) return const [];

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
    // Icons and buttons round a screenshot's text come out as signs.
    if (p.isNotEmpty && !(countWords(p) < 10 && _signs.hasMatch(p))) out.add(p);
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
  // The page ends inside a word, whose rest is on another.
  if (out.isNotEmpty) out.last = out.last.replaceFirst(RegExp(r'\s+\p{L}+[-‐]$', unicode: true), ' …');
  // A menu, a poster, a table: nothing in it is a passage to read.
  if (!out.any((p) => countWords(p) >= 15)) return const [];
  return _artificial(out);
}

/// The "I" of lettering without feet, which comes out as a bar.
final _barForI = RegExp(r"(?<![^\s“”‘’(\x22'—-])\|(?=[\s'’.,?!]|$)");

/// A reader's name or an address, which may hold any sign.
final _name = RegExp(r'@|\w[./]\w');
final _formula = RegExp(r'[\^*_=<>|{}\\€~¢¥§]|\p{L}\d+\p{L}', unicode: true);
final _signs = RegExp(r'[\\<>{}=©®|]|(^|[\s(])@([\s)]|$)');

/// "Al" as "AI", which most lettering on screens draws alike, where the
/// picture speaks of that: with it whole somewhere, or before a small letter,
/// as the name Al seldom is. The names that have it are left.
List<String> _artificial(List<String> said) {
  final all = said.join('\n');
  if (!RegExp(r"\bAI\b|OpenAl\b|\bAl['’]?s? \p{Ll}|\bAl[.,;:)]", unicode: true).hasMatch(all)) return said;
  return [
    for (final p in said)
      p
          .replaceAll(RegExp(r'\bOpenAl\b'), 'OpenAI')
          .replaceAll(RegExp(r'(?<!\bet )\bAl\b(?!-?(Jazeera|Qaeda|Gore|Pacino|Capone)|-\p{Lu}|\.? \d)', unicode: true), 'AI'),
  ];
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
/// and what Tesseract makes of a raised note number, of a bullet and of the
/// "I" of lettering without feet put right.
String _mended(String lines) => lines
    .replaceAllMapped(RegExp(r'(\p{Ll})[-‐]\n(\p{Ll})', unicode: true), (m) => '${m[1]}${m[2]}')
    .replaceAll('\n', ' ')
    .replaceAll(RegExp(r'(?<=[.,;:?!’”"\)])[*°®][”"’“*°]*(?=\s|$)'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(_barForI, 'I')
    .replaceFirst(RegExp(r'^\s*(?:[+»«°©®•*>~¢-]|[eo](?= \p{Lu})|O(?= \p{Lu}\p{Ll}))\s+', unicode: true), '')
    .trim();
