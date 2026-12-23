// Whether a title the summary model wrote still names what the article's own
// title did. The model is told to keep the names, and does not always.

final _titleWord = RegExp(r"[\p{L}\p{N}]+", unicode: true);

const _accents = {
  'ά': 'α', 'έ': 'ε', 'ή': 'η', 'ί': 'ι', 'ϊ': 'ι', 'ΐ': 'ι', 'ό': 'ο', 'ύ': 'υ', 'ϋ': 'υ', 'ΰ': 'υ', 'ώ': 'ω', 'ς': 'σ', //
  'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ç': 'c', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'í': 'i', 'ï': 'i', 'ñ': 'n',
  'ó': 'o', 'ô': 'o', 'ö': 'o', 'ú': 'u', 'ü': 'u',
};

String _plain(String s) => s.toLowerCase().split('').map((c) => _accents[c] ?? c).join();

List<String> _wordsOf(String s) => [
      for (final m in _titleWord.allMatches(s.replaceAll(RegExp(r"['’]s\b"), ''))) m[0]!,
    ];

/// The names in [title]: its words that [text], the article, writes with a
/// capital inside its sentences. The title's own capitals say nothing, as
/// many titles have one on every word.
Set<String> namesInTitle(String title, String text) {
  final wanted = {for (final w in _wordsOf(title)) if (w.length > 1) _plain(w)};
  if (wanted.isEmpty) return const {};
  final capital = <String, int>{};
  final small = <String, int>{};
  // The title at the head of the text is no evidence.
  final body = text.replaceAll(title.trim(), '\n');
  for (final m in _titleWord.allMatches(body)) {
    final word = m[0]!;
    final key = _plain(word);
    if (!wanted.contains(key) || word[0].toLowerCase() == word[0].toUpperCase()) continue;
    if (word[0] == word[0].toLowerCase()) {
      small[key] = (small[key] ?? 0) + 1;
      continue;
    }
    // At the start of a sentence, a line or a quotation any word has one.
    var i = m.start - 1;
    while (i >= 0 && body[i] == ' ') {
      i--;
    }
    if (i < 0 || '.!?…:;•*\n"“‘«([—–'.contains(body[i])) continue;
    capital[key] = (capital[key] ?? 0) + 1;
  }
  return {for (final MapEntry(key: w, value: n) in capital.entries) if (n > (small[w] ?? 0)) w};
}

/// "stalin" and "stalinism", "Ελλάδα" and "Ελλάδας": the same name.
bool _sameName(String a, String b) {
  if (a == b) return true;
  final short = a.length < b.length ? a.length : b.length;
  var same = 0;
  while (same < short && a[same] == b[same]) {
    same++;
  }
  return same >= 4 && same >= short * 0.7;
}

bool _greek(String s) =>
    RegExp(r'[\u0370-\u03FF\u1F00-\u1FFF]').allMatches(s).length * 2 > RegExp(r'\p{L}', unicode: true).allMatches(s).length;

/// Whether [suggested] keeps at least half of the names in [own], the title
/// the article came with, [text] being the article. Passed, too, when there
/// is no telling: the two are in different alphabets, [own] is only the
/// start of a long first line, or it names nothing.
bool keepsNames(String own, String suggested, String text) {
  if (own.trimRight().endsWith('…') || _greek(own) != _greek(suggested)) return true;
  final names = namesInTitle(own, text);
  if (names.isEmpty) return true;
  final has = _wordsOf(suggested).map(_plain).toList();
  final kept = names.where((n) => has.any((w) => _sameName(n, w))).length;
  return kept * 2 >= names.length;
}
