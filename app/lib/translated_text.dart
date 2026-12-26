import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:tomevoice_document/tomevoice_document.dart';

import 'article.dart' show articleLanguage;

/// The languages articles are translated into.
const translationLanguages = ['en', 'el'];

/// An article's words in another language, by DeepL (see
/// article_translations.dart), kept beside the article (see [fileName]). The
/// article itself is never changed: its paragraphs are said by these as it is
/// laid out, so it can be had back at any time, and one whose text has
/// changed since keeps what was translated of it.
class ArticleTranslation {
  const ArticleTranslation({required this.from, this.to = 'en', this.said = const {}, this.done = false, this.shown});

  static const fileName = 'translation.json';
  static const _by = 'deepl';

  /// The name one into [to] is kept by while another is the article's.
  static String asideName(String to) => 'translation-$to.json';

  /// The language the article is in.
  final String from;

  /// The one it is put into, of [translationLanguages].
  final String to;

  /// What each paragraph, heading and caption says, by its own words.
  final Map<String, String> said;

  /// Whether all of it is there.
  final bool done;

  /// Whether the article is read by it; null when it was only just finished,
  /// and is to be as soon as nobody is reading the article.
  final bool? shown;

  bool get waits => done && shown == null;

  ArticleTranslation copyWith({Map<String, String>? said, bool? done, bool? shown}) =>
      ArticleTranslation(from: from, to: to, said: said ?? this.said, done: done ?? this.done, shown: shown ?? this.shown);

  Map<String, Object?> toJson() =>
      {'from': from, 'to': to, 'by': _by, 'done': done, if (shown != null) 'shown': shown, 'said': said};

  /// The one kept in book folder [dir], or put [aside] there, by its
  /// language; null without.
  static ArticleTranslation? keptIn(String dir, {String? aside}) {
    final file = File('$dir/${aside == null ? fileName : asideName(aside)}');
    if (!file.existsSync()) return null;
    try {
      final raw = jsonDecode(file.readAsStringSync()) as Map;
      // Begun by the model on the phone, which translated before: not gone
      // on with in other words. One it finished stands.
      if (raw['by'] != _by && raw['done'] != true) return null;
      return ArticleTranslation(
        from: raw['from'] as String,
        to: raw['to'] as String? ?? 'en',
        said: {for (final e in (raw['said'] as Map).entries) e.key as String: e.value as String},
        done: raw['done'] == true,
        shown: raw['shown'] as bool?,
      );
    } on Object {
      return null; // Unreadable: written again if it is asked for.
    }
  }

  /// What of [book] it has nothing for.
  List<String> left(Book book) {
    // One laid out by it already has its words from here.
    final here = said.values.toSet();
    return [for (final t in textsToTranslate(book)) if (!said.containsKey(t) && !here.contains(t)) t];
  }

  /// [book] as it reads by it. Every paragraph stays at its place, so
  /// that a saved place, a quote or a picture is where it was; one with no
  /// translation stands as it is.
  Book over(Book book) {
    final now = book.copyWith(
      metadata: book.metadata.copyWith(language: to),
      sections: [
        for (final s in book.sections)
          Section(
            id: s.id,
            index: s.index,
            title: s.title == null ? null : said[s.title!.trim()] ?? s.title,
            href: s.href,
            blocks: [for (final b in s.blocks) _block(b)],
          ),
      ],
      toc: [
        for (final t in book.toc) TocEntry(title: said[t.title.trim()] ?? t.title, sectionIndex: t.sectionIndex, href: t.href),
      ],
    );
    return now.copyWith(wordCount: wordCountOf(now));
  }

  Block _block(Block b) {
    final text = said[b.text];
    if (text == null || text == b.text) return b;
    return Block(
      id: b.id,
      role: b.role,
      text: text,
      sentences: segmentSentences(text, words: false),
      anchor: b.anchor,
      language: to,
      image: b.image,
      imageWidth: b.imageWidth,
      imageHeight: b.imageHeight,
      links: _links(b, text),
      look: b.look,
    );
  }

  /// The links of [b] that can be told in [text]: all of it, or words that
  /// are the same in both, as names and titles mostly are. The rest are in
  /// the article as it was written.
  static List<TextLink> _links(Block b, String text) {
    final out = <TextLink>[];
    var from = 0;
    for (final l in b.links) {
      if (l.start == 0 && l.end == b.text.length) return [(start: 0, end: text.length, href: l.href)];
      final words = b.text.substring(l.start, l.end);
      final at = text.indexOf(words, from);
      if (at < 0 || words.length < 3) continue;
      from = at + words.length;
      out.add((start: at, end: from, href: l.href));
    }
    return out;
  }

  /// The paragraph [text], sentence [sentence] of [sentences] of which is
  /// asked for, in the words it was translated from, from about there on;
  /// null for one that was not.
  String? original(String text, {int sentence = 0, int sentences = 1}) {
    final own = said.entries.where((e) => e.value == text).firstOrNull?.key;
    if (own == null) return null;
    final words = own.split(RegExp(r'\s+'));
    return words.skip(words.length * sentence ~/ math.max(1, sentences)).join(' ');
  }
}

final _aLetter = RegExp(r'\p{L}', unicode: true);

/// What of [book] is to be translated, each once and in its order: all that
/// is words, but not its tables and its code.
List<String> textsToTranslate(Book book) {
  final out = <String>{};
  void add(String? text) {
    if (text != null && _aLetter.hasMatch(text)) out.add(text);
  }

  for (final s in book.sections) {
    // One in a single piece is only called by its title, or its file's name.
    if (book.sections.length > 1) add(s.title?.trim());
    for (final b in s.blocks) {
      if (const {BlockRole.grid, BlockRole.code, BlockRole.math, BlockRole.pageNumber, BlockRole.runningHeader}.contains(b.role)) {
        continue;
      }
      add(b.text);
    }
  }
  for (final t in book.toc.length > 1 ? book.toc : const <TocEntry>[]) {
    add(t.title.trim());
  }
  return out.toList();
}

/// One thing to ask for: a paragraph, or a piece of one too long to be asked
/// for at once.
typedef TranslationPiece = ({String of, int piece, int pieces, String text});

/// [texts] in pieces, as many together as are asked for at once: [most]
/// characters, well under the 128 KiB DeepL takes in any alphabet, and no
/// more than [many]. Each lot is kept as it comes, so they are not larger.
List<List<TranslationPiece>> translationBatches(List<String> texts, {int most = 8000, int many = 25}) {
  final out = <List<TranslationPiece>>[];
  var held = 0;
  for (final text in texts) {
    final cut = _pieces(text, most);
    for (final (i, words) in cut.indexed) {
      if (out.isEmpty || held + words.length > most || out.last.length >= many) {
        out.add([]);
        held = 0;
      }
      out.last.add((of: text, piece: i, pieces: cut.length, text: words));
      held += words.length;
    }
  }
  return out;
}

/// [text] cut at the ends of sentences, or between words where it has none,
/// into pieces of at most [most] characters.
List<String> _pieces(String text, int most) {
  if (text.length <= most) return [text];
  final out = <String>[];
  void add(String words) {
    if (words.isEmpty) return;
    if (out.isNotEmpty && out.last.length + words.length < most) {
      out.last = '${out.last} $words';
    } else {
      out.add(words);
    }
  }

  for (final s in segmentSentences(text, words: false)) {
    var rest = text.substring(s.startOffset, s.endOffset).trim();
    while (rest.length > most) {
      final space = rest.lastIndexOf(' ', most);
      final at = space < most ~/ 2 ? most : space;
      add(rest.substring(0, at).trim());
      rest = rest.substring(at).trim();
    }
    add(rest);
  }
  return out;
}

/// The place [at] of [from], in [to], which is the same article in another
/// language: the same paragraph, and about as far into it.
ReadingCursor acrossTranslation(Book from, Book to, ReadingCursor at) {
  int sentences(Book b) {
    if (at.sectionIndex >= b.sections.length) return 0;
    final blocks = b.sections[at.sectionIndex].blocks;
    return at.blockIndex < blocks.length ? blocks[at.blockIndex].sentences.length : 0;
  }

  final had = sentences(from), has = sentences(to);
  if (had == 0 || has == 0 || had == has) return at;
  return at.copyWith(sentenceIndex: (at.sentenceIndex * has ~/ had).clamp(0, has - 1));
}

/// The language [book] is in, as far as can be told: by its letters, what its
/// page says, or the small words of English in it. Null when it cannot, or
/// there is next to nothing to translate.
String? languageOf(Book book) {
  final text = StringBuffer();
  for (final b in [for (final s in book.sections) ...s.blocks]) {
    if (text.length > 6000) break;
    text
      ..write(b.text)
      ..write(' ');
  }
  if (text.length < 40) return null;
  final code = articleLanguage('$text', book.metadata.language)?.split('-').first;
  return code ?? (_looksEnglish('$text') ? 'en' : null);
}

final _word = RegExp(r"[\p{L}']+", unicode: true);

bool _looksEnglish(String text) {
  const common = {'the', 'and', 'of', 'to', 'that', 'is', 'you', 'it', 'was', 'for', 'with', 'this'};
  final words = [for (final m in _word.allMatches(text)) m[0]!.toLowerCase()];
  return words.where(common.contains).length > words.length * 0.1;
}
