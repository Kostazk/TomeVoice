import 'package:tomevoice_document/tomevoice_document.dart' show ComicLine;

// Greek as it is written today: in capitals, and as Tesseract gives it back
// from a picture. Its Greek data was taught old spelling along with new, so
// that a plain accent comes out as a breathing or a circumflex now and then,
// and a Latin name as the Greek letters nearest to it.

/// [text] in capitals. Greek ones have no accents (Κριτική, ΚΡΙΤΙΚΗ), but
/// for the word "or", which is told from "the" by its own.
String inCapitals(String text) {
  if (!_greek.hasMatch(text)) return text.toUpperCase();
  return text
      .replaceAllMapped(_or, (m) => '\u0000')
      // Two vowels an accent kept apart are kept apart by dots: ΜΑΪΟΣ.
      .replaceAllMapped(RegExp('([άέόύΆΈΌΎ])([ιυ])'), (m) => '${m[1]}${m[2] == 'ι' ? 'ϊ' : 'ϋ'}')
      .replaceAllMapped(RegExp('[ΐΰ]'), (m) => m[0] == 'ΐ' ? 'ϊ' : 'ϋ')
      .toUpperCase()
      .replaceAllMapped(RegExp('[ΆΈΉΊΌΎΏ]'), (m) => _bareCapital[m[0]]!)
      .replaceAll('\u0000', 'Ή');
}

final _greek = RegExp(r'[\u0370-\u03FF\u1F00-\u1FFF]');
final _or = RegExp(r'(?<![\p{L}\p{M}])[ήΉ](?![\p{L}\p{M}])', unicode: true);
const _bareCapital = {'Ά': 'Α', 'Έ': 'Ε', 'Ή': 'Η', 'Ί': 'Ι', 'Ό': 'Ο', 'Ύ': 'Υ', 'Ώ': 'Ω'};

/// [text] as a page in Greek of today has it, read from a picture: its
/// accents, whatever they came out as, the one there is now, on a word that
/// can have it; and its letter mu for the sign that looks the same.
String modernGreek(String text) {
  if (!_greek.hasMatch(text)) return text;
  return text.replaceAll('\u00B5', 'μ').replaceAllMapped(_greekWord, (m) => m[0] == 'Όι' ? 'Οι' : _oneAccent(m[0]!));
}

final _greekWord = RegExp(r'[\u0370-\u03FF\u1F00-\u1FFF]+');

String _oneAccent(String word) {
  if (!_old.hasMatch(word)) return _misplaced(word);
  if (word == 'Ὅι') return 'Οι';
  final letters = word.split('');
  int? breathing;
  var toned = false;
  for (final (i, l) in letters.indexed) {
    if (_plain[l] case final plain?) {
      letters[i] = plain;
      if (_toned.containsKey(plain)) breathing = i;
    } else if (_accented[l] case final accented?) {
      letters[i] = accented;
      toned = true;
    } else if (_untoned.containsKey(l)) {
      toned = true;
    }
  }
  final said = letters.join();
  // One syllable has none, but for the word "or".
  if (_vowels.allMatches(said).length < 2) {
    if (said == 'ή' || said == 'Ή') return said;
    return [for (final (i, l) in letters.indexed) l == word[i] ? l : _untoned[l] ?? l].join();
  }
  if (!toned && breathing != null) letters[breathing] = _toned[letters[breathing]]!;
  return _misplaced(letters.join());
}

/// [word] without an accent further from its end than one can be, where it
/// has another: a capital's is often seen where there is none.
String _misplaced(String word) {
  final parts = _vowels.allMatches(word).toList();
  final toned = [for (final (i, p) in parts.indexed) if (_tone.hasMatch(p[0]!)) i];
  if (toned.length < 2 || parts.length - toned.first <= 4) return word;
  final p = parts[toned.first];
  return word.replaceRange(p.start, p.end, [for (final l in p[0]!.split('')) _untoned[l] ?? l].join());
}

/// Whether [word], as the Greek data read it, is no word of Greek: signs
/// among its letters, an s for a word's end inside it, two accents side by
/// side, no vowel, or letters that never stand together.
bool _notGreek(String word) {
  final said = word.replaceAll(_outer, '');
  final letters = modernGreek(said);
  if (!RegExp(r'\p{L}{2}', unicode: true).hasMatch(letters)) return false;
  if (RegExp(r"\p{L}[^\p{L}\p{M}\s'’.\-‐–—/]+\p{L}|ς\p{L}|\p{Ll}\p{Lu}", unicode: true).hasMatch(letters)) return true;
  final parts = _vowels.allMatches(letters).toList();
  if (parts.isEmpty) return letters != letters.toUpperCase() && !letters.contains('.');
  final toned = [for (final (i, p) in parts.indexed) if (_tone.hasMatch(p[0]!)) i];
  for (var i = 1; i < toned.length; i++) {
    if (toned[i] - toned[i - 1] != 2) return true;
  }
  return RegExp('[βγδζθκλμνξπρστφχψ]{4}|[αεηιουωάέήίόύώϊϋΐΰ]{5}').hasMatch(letters.toLowerCase());
}

/// The lines of a page in Greek, [greek] as read by the Greek data alone,
/// with the names in Latin letters that [both], the same page read by the
/// Greek and the English data together, has where [greek] has no word.
List<ComicLine> withLatinNames(List<ComicLine> greek, List<ComicLine> both) => [
      for (final l in greek)
        () {
          final words = l.text.split(' ');
          final same = both.where((o) => (o.top - l.top).abs() * 2 < l.height && (o.left - l.left).abs() < l.height * 2).firstOrNull;
          final others = same?.text.split(' ');
          if (others == null || others.length != words.length) return l;
          var put = false;
          for (final (i, w) in words.indexed) {
            if (_latin.hasMatch(others[i]) && !_greek.hasMatch(others[i]) && _notGreek(w)) {
              words[i] = others[i];
              put = true;
            }
          }
          if (!put) return l;
          return l.saying(words.join(' '), confidence: same!.confidence > l.confidence ? same.confidence : l.confidence);
        }(),
    ];

/// Whether there is a word among [greek] that may be a name in Latin letters.
bool mayHaveLatin(List<ComicLine> greek) => greek.any((l) => l.text.split(' ').any(_notGreek));

final _latin = RegExp('[A-Za-z]{2}');
final _outer = RegExp(r'^[^\p{L}]+|[^\p{L}]+$', unicode: true);
final _vowels = RegExp('[αΑεΕοΟυΥ][ιί]|[αΑεΕηΗοΟ][υύ]|[αεηιουωάέήίόύώϊϋΐΰΑΕΗΙΟΥΩΆΈΉΊΌΎΏΪΫ]');
final _tone = RegExp('[άέήίόύώΐΰΆΈΉΊΌΎΏ]');
final _old = RegExp(r'[\u1F00-\u1FFF]');
const _toned = {
  'α': 'ά', 'ε': 'έ', 'η': 'ή', 'ι': 'ί', 'ο': 'ό', 'υ': 'ύ', 'ω': 'ώ', 'ϊ': 'ΐ', 'ϋ': 'ΰ',
  'Α': 'Ά', 'Ε': 'Έ', 'Η': 'Ή', 'Ι': 'Ί', 'Ο': 'Ό', 'Υ': 'Ύ', 'Ω': 'Ώ',
};
final _untoned = {for (final MapEntry(:key, :value) in _toned.entries) value: key};

Map<String, String> _each(Map<String, String> of) => {
      for (final MapEntry(:key, :value) in of.entries)
        for (final l in key.split('')) l: value,
    };

/// Letters with a breathing or a length mark and no accent, and as they are
/// without; and those with an accent, and as they are with today's.
final _plain = _each(_breathings);
final _accented = _each(_accents);
const _breathings = {
  'ἀἁᾀᾁᾰᾱᾳ': 'α',
  'ἈἉᾈᾉᾸᾹᾼ': 'Α',
  'ἐἑ': 'ε',
  'ἘἙ': 'Ε',
  'ἠἡᾐᾑῃ': 'η',
  'ἨἩᾘᾙῌ': 'Η',
  'ἰἱῐῑ': 'ι',
  'ἸἹῘῙ': 'Ι',
  'ὀὁ': 'ο',
  'ὈὉ': 'Ο',
  'ὐὑῠῡ': 'υ',
  'ὙῨῩ': 'Υ',
  'ὠὡᾠᾡῳ': 'ω',
  'ὨὩᾨᾩῼ': 'Ω',
  'ῤῥ': 'ρ',
  'Ῥ': 'Ρ',
};
const _accents = {
  'ἂἃἄἅἆἇὰάᾂᾃᾄᾅᾆᾇᾲᾴᾶᾷ': 'ά',
  'ἊἋἌἍἎἏᾊᾋᾌᾍᾎᾏᾺΆ': 'Ά',
  'ἒἓἔἕὲέ': 'έ',
  'ἚἛἜἝῈΈ': 'Έ',
  'ἢἣἤἥἦἧὴήᾒᾓᾔᾕᾖᾗῂῄῆῇ': 'ή',
  'ἪἫἬἭἮἯᾚᾛᾜᾝᾞᾟῊΉ': 'Ή',
  'ἲἳἴἵἶἷὶίῖ': 'ί',
  'ἺἻἼἽἾἿῚΊ': 'Ί',
  'ὂὃὄὅὸό': 'ό',
  'ὊὋὌὍῸΌ': 'Ό',
  'ὒὓὔὕὖὗὺύῦ': 'ύ',
  'ὛὝὟῪΎ': 'Ύ',
  'ὢὣὤὥὦὧὼώᾢᾣᾤᾥᾦᾧῲῴῶῷ': 'ώ',
  'ὪὫὬὭὮὯᾪᾫᾬᾭᾮᾯῺΏ': 'Ώ',
  'ῒΐῗ': 'ΐ',
  'ῢΰῧ': 'ΰ',
};
