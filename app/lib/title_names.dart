// Whether a title the summary model wrote still names what the article's own
// title did, and names nobody the article does not. The model is told both,
// and does not always.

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
  // The title at the head of the text is no evidence.
  return _namesIn(text.replaceAll(title.trim(), '\n'), only: wanted);
}

/// The words [body] writes with a capital inside its sentences, more often
/// than without; of those in [only], when given.
Set<String> _namesIn(String body, {Set<String>? only}) {
  final capital = <String, int>{};
  final small = <String, int>{};
  for (final m in _titleWord.allMatches(body)) {
    final word = m[0]!;
    if (word[0].toLowerCase() == word[0].toUpperCase()) continue;
    final key = _plain(word);
    if (!(only?.contains(key) ?? true)) continue;
    if (word[0] == word[0].toLowerCase()) {
      small[key] = (small[key] ?? 0) + 1;
      continue;
    }
    if (_opens(body, m.start)) continue;
    capital[key] = (capital[key] ?? 0) + 1;
  }
  return {for (final MapEntry(key: w, value: n) in capital.entries) if (n > (small[w] ?? 0)) w};
}

/// Whether a sentence, a line or a quotation begins at [at] in [text], where
/// any word has a capital.
bool _opens(String text, int at) {
  var i = at - 1;
  while (i >= 0 && text[i] == ' ') {
    i--;
  }
  return i < 0 || '.!?…:;•*\n"“‘«([—–'.contains(text[i]);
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

/// Names in [title] or [summary], written by the model, that [text], the
/// article, never gives: "Michael Craven" for one that only calls somebody
/// craven. Two words or more with a capital, one of them nowhere in the
/// article and none a name in it; in Greek, where little else has a capital
/// inside a sentence, a surname by itself too. Of a Greek article told in
/// English, only names that sound Greek; the other way about there is no
/// telling, and none are found.
Set<String> madeUpNames(String text, {required String title, String summary = ''}) {
  if (_greek('$title $summary') != _greek(text)) return _greek(text) ? _madeUpInLatin(text, '$title. $summary') : const {};
  final names = _namesIn(text);
  final words = {for (final m in _titleWord.allMatches(text)) _plain(m[0]!)};
  final short = {
    for (final m in RegExp(r'\p{Lu}(?:\.?\p{Lu})+', unicode: true).allMatches(text)) m[0]!.replaceAll('.', ''),
  };

  Iterable<String> strangers(String written) sync* {
    final whole = <String>{};
    for (final run in _capitalised(written)) {
      if (names.any((n) => run.any((w) => _sameName(n, _plain(w))))) continue;
      if (run.every((w) => words.any((t) => _sameName(t, _plain(w))))) continue;
      // The United States, of an article that says US.
      final initials = run.map((w) => w[0]).join();
      if (short.any((s) => s.startsWith(initials) && s.length <= initials.length + 1)) continue;
      whole.addAll(run);
      yield run.join(' ');
    }
    if (!_greek(written)) return;
    for (final m in _titleWord.allMatches(written)) {
      final word = m[0]!;
      final key = _plain(word);
      if (word.length < 4 || whole.contains(word) || word[0] == word[0].toLowerCase() || word == word.toUpperCase() || _opens(written, m.start)) continue;
      if (_knownToAll.any((k) => _sameName(k, key)) || words.any((t) => _sameName(t, key))) continue;
      yield word;
    }
  }

  final out = strangers(summary).toSet();
  // A title with a capital on every word does not say which are names.
  if (!_everyWord(title)) return out..addAll(strangers(title));
  final has = _wordsOf(title).map(_plain).toSet();
  return out..addAll([for (final n in out) if (n.split(' ').any((w) => has.any((h) => _sameName(h, _plain(w))))) n]);
}

/// How [word] sounds, near enough, in Latin letters whichever it has:
/// "Μητσοτάκης" and "Mitsotakis" are the same.
String _sound(String word) {
  var s = _plain(word);
  for (final (from, to) in const [
    ('ου', 'u'), ('αι', 'e'), ('ει', 'i'), ('οι', 'i'), ('ευ', 'ev'), ('αυ', 'av'), ('μπ', 'b'), ('ντ', 'd'), ('γκ', 'g'), ('γγ', 'ng'), //
    ('α', 'a'), ('β', 'v'), ('γ', 'g'), ('δ', 'd'), ('ε', 'e'), ('ζ', 'z'), ('η', 'i'), ('θ', 'th'), ('ι', 'i'), ('κ', 'k'), ('λ', 'l'), ('μ', 'm'),
    ('ν', 'n'), ('ξ', 'x'), ('ο', 'o'), ('π', 'p'), ('ρ', 'r'), ('σ', 's'), ('τ', 't'), ('υ', 'i'), ('φ', 'f'), ('χ', 'h'), ('ψ', 'ps'), ('ω', 'o'),
    ('ph', 'f'), ('ch', 'h'), ('kh', 'h'), ('gh', 'g'), ('dh', 'd'), ('ou', 'u'), ('ei', 'i'), ('oi', 'i'), ('ai', 'e'), ('y', 'i'), ('c', 'k'), ('w', 'o'),
  ]) {
    s = s.replaceAll(from, to);
  }
  return s.replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
}

/// How Greek names end in Latin letters, and surnames that can be no other
/// word.
final _greekEnding = RegExp(r'(as|is|os|ou|a|i)$');
final _greekSurname = RegExp(r'..(akis|idis|iadis|opoulos|opoulou|oglou)$');

/// The names in [written], in English, that sound Greek and that [text], in
/// Greek, never gives.
Set<String> _madeUpInLatin(String text, String written) {
  final names = {for (final n in _namesIn(text)) _sound(n)};
  final words = {for (final w in {for (final m in _titleWord.allMatches(text)) m[0]!}) _sound(w)};
  bool made(List<String> run) {
    final said = run.map(_sound);
    return !names.any((n) => said.any((w) => _sameName(n, w))) && !said.every((w) => words.any((t) => _sameName(t, w)));
  }

  final out = <String>{};
  for (final run in _capitalised(written)) {
    // "Prime Minister Kyriakos Mitsotakis": the end of it is the name.
    var at = run.length;
    while (at > 0 && _greekEnding.hasMatch(run[at - 1])) {
      at--;
    }
    final name = run.sublist(at);
    if (name.length > 1 && made(name)) out.add(name.join(' '));
  }
  for (final word in _wordsOf(written)) {
    if (word[0] == word[0].toLowerCase() || !_greekSurname.hasMatch(word) || out.any((n) => n.contains(word))) continue;
    if (made([word])) out.add(word);
  }
  return out;
}

/// What a Greek summary may write with a capital though its article does
/// not say it: nobody's name.
const _knownToAll = {
  'ελλαδα', 'ελληνες', 'ελληνικη', 'ευρωπη', 'ευρωπαικη', 'ευρωπαιοι', 'αμερικη', 'αμερικανοι', 'αθηνα', 'ηνωμενεσ', 'πολιτειεσ', 'δυση', 'μεσογειοσ', //
  'βουλη', 'συνταγμα', 'πρωθυπουργοσ', 'προεδροσ', 'κυβερνηση', 'κοινοβουλιο', 'δημοκρατια', 'δικαιοσυνη', 'εκκλησια', 'αριστερα', 'δεξια', 'κεντρο',
  'κρατοσ', 'θεοσ', 'χριστουγεννα', 'πασχα', 'διαδικτυο', 'ιντερνετ', 'τεχνητη', 'νοημοσυνη', 'πανεπιστημιο', 'υπουργειο', 'παγκοσμιοσ', 'πολεμοσ',
  'ιανουαριοσ', 'φεβρουαριοσ', 'μαρτιοσ', 'απριλιοσ', 'ιουνιοσ', 'ιουλιοσ', 'αυγουστοσ', 'σεπτεμβριοσ', 'οκτωβριοσ', 'νοεμβριοσ', 'δεκεμβριοσ',
};

/// Whether [written] has one of [names] in it, whole or by a word of it
/// ("Musk" of "Elon Musk"), in whatever case its language puts it.
bool saysName(String written, Set<String> names) =>
    names.any(written.contains) ||
    [
      for (final w in _wordsOf(written))
        if (w.length > 3 && w[0] != w[0].toLowerCase()) _plain(w),
    ].any((w) => names.any((n) => n.split(' ').any((p) => p.length > 3 && _sameName(_plain(p), w))));

/// Words that are no part of a name, whatever they are written with.
const _littleWords = {
  'the', 'an', 'in', 'on', 'at', 'of', 'to', 'and', 'or', 'but', 'by', 'for', 'as', 'if', 'is', 'it', 'its', 'he', 'she', 'his', 'her', //
  'they', 'we', 'do', 'did', 'does', 'can', 'will', 'has', 'have', 'are', 'was', 'were', 'no', 'not', 'this', 'that', 'when', 'while', 'how', 'why', 'what', 'who', 'with', 'from', 'both',
  'ο', 'η', 'το', 'οι', 'τα', 'του', 'τη', 'την', 'τησ', 'των', 'τον', 'τουσ', 'στο', 'στη', 'στην', 'στον', 'στουσ', 'στισ', 'στα', 'ενασ',
  'μια', 'ενα', 'και', 'με', 'για', 'απο', 'σε', 'αν', 'ωσ', 'πωσ', 'που', 'γιατι', 'οταν', 'ενω',
};

/// The runs of two words or more with a capital in [written], little words
/// at their start left out.
Iterable<List<String>> _capitalised(String written) sync* {
  var run = <String>[];
  var end = -1;
  final s = written.replaceAll(RegExp(r"['’]s\b"), '');
  for (final m in _titleWord.allMatches(s)) {
    final word = m[0]!;
    final capital = word[0] != word[0].toLowerCase() && (word.length > 1);
    if (run.isNotEmpty && (!capital || s.substring(end, m.start).trim().isNotEmpty)) {
      if (run.length > 1) yield run;
      run = [];
    }
    if (capital && !(run.isEmpty && _littleWords.contains(_plain(word)))) run.add(word);
    end = m.end;
  }
  if (run.length > 1) yield run;
}

/// Whether [title] has a capital on every word that matters, as English
/// titles can and Greek ones do not.
bool _everyWord(String title) {
  if (_greek(title)) return false;
  final long = [for (final w in _wordsOf(title).skip(1)) if (w.length > 3) w];
  return long.isNotEmpty && long.where((w) => w[0] != w[0].toLowerCase()).length * 3 >= long.length * 2;
}

/// [summary] without its sentences that have one of [names]; empty when all
/// do.
String withoutNames(String summary, Set<String> names) => [
      for (final m in RegExp(r'[^.!?;…]+(?:[.!?;…]+["”»)]*|$)').allMatches(summary))
        if (!saysName(m[0]!, names)) m[0]!.trim(),
    ].where((s) => s.isNotEmpty).join(' ');
