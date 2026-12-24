import '../model.dart';
import '../segment.dart';

/// Words an article needs before it is cut into chapters: some six minutes
/// of reading. A shorter one is read in one go, and a list of parts only
/// stands in its way.
const articleChapterWords = 1200;

/// The fewest words between two chapter starts. A heading that comes sooner
/// stays a heading inside the chapter it is in.
const _chapterWords = 150;

/// A long web article, or a long page copied into the app, with its own
/// headings as chapters. Such a book comes as one section, so nothing in it
/// could be jumped to. The book as it is (the same object) when it already
/// has parts, is short, or has too few headings to be worth a list.
///
/// [article] says the book was read from a web page, for one kept as an EPUB
/// with its pictures: any other EPUB says itself where its chapters are.
Book articleChapters(Book book, {bool article = false}) {
  if (book.source != SourceKind.html && !(article && book.source == SourceKind.epub)) return book;
  if (book.sections.length != 1 || book.toc.length > 1 || book.wordCount < articleChapterWords) return book;
  final whole = book.sections.single;
  final starts = <int>[0];
  var words = 0;
  for (var i = 0; i < whole.blocks.length; i++) {
    final b = whole.blocks[i];
    if (b.role == BlockRole.heading && words >= _chapterWords) {
      starts.add(i);
      words = 0;
    }
    if (b.speakable && b.role != BlockRole.heading) words += countWords(b.text);
  }
  // Too little after the last heading to stand on its own.
  if (starts.length > 1 && words < _chapterWords) starts.removeLast();
  if (starts.length < 3) return book;
  return _cut(book, starts, [
    whole.title ?? book.metadata.title,
    for (final s in starts.skip(1)) whole.blocks[s].text,
  ]);
}

/// [book], of one section, cut at the blocks [starts], the first being 0,
/// into chapters called [titles].
Book _cut(Book book, List<int> starts, List<String> titles) {
  final whole = book.sections.single;
  final sections = [
    for (var c = 0; c < starts.length; c++)
      Section(
        id: 's$c',
        index: c,
        title: titles[c],
        href: whole.href,
        blocks: whole.blocks.sublist(starts[c], c + 1 < starts.length ? starts[c + 1] : whole.blocks.length),
      ),
  ];
  return book.copyWith(
    sections: sections,
    toc: [for (final s in sections) TocEntry(title: s.displayTitle, sectionIndex: s.index)],
  );
}

/// Words in each part of a long article that has no headings of its own.
const _partWords = 500;

/// A part of an article with no headings of its own, to be given a name:
/// the block it starts at, and how that block opens, to know it again when
/// the article is read anew from its file.
class ArticlePart {
  const ArticlePart(this.block, this.opens, this.title);
  final int block;
  final String opens;
  final String title;

  ArticlePart called(String title) => ArticlePart(block, opens, title);

  Map<String, Object?> toJson() => {'block': block, 'opens': opens, 'title': title};
  static ArticlePart fromJson(Map<String, Object?> json) =>
      ArticlePart(json['block'] as int, json['opens'] as String, json['title'] as String);
}

String _opening(Block b) => b.text.length <= 60 ? b.text : b.text.substring(0, 60);

/// Where a long article that came with no chapters could be cut, evenly and
/// always at a paragraph; none for any other book, or a short one. Each is
/// called by its first words until it has a name.
///
/// [article] as for [articleChapters]; it lets in words pasted with no look
/// of their own, too, which are kept as plain text.
List<ArticlePart> articleParts(Book book, {bool article = false}) {
  final other = article && (book.source == SourceKind.epub || book.source == SourceKind.text);
  if (book.source != SourceKind.html && !other) return const [];
  if (book.sections.length != 1 || book.toc.length > 1 || book.wordCount < articleChapterWords) return const [];
  final blocks = book.sections.single.blocks;
  final counts = [for (final b in blocks) b.speakable ? countWords(b.text) : 0];
  final total = counts.fold(0, (a, b) => a + b);
  final wanted = (total / _partWords).round();
  if (wanted < 2) return const [];
  final starts = <int>[0];
  var before = 0;
  for (var i = 0; i < blocks.length && starts.length < wanted; i++) {
    // A line on its own (a caption, a break, a quotation's source) is no
    // place to start.
    if (before >= total * starts.length / wanted && counts[i] >= 25 && blocks[i].role != BlockRole.heading) {
      // With the heading over it, if it has one.
      var at = i;
      while (at > starts.last + 1 && blocks[at - 1].role == BlockRole.heading) {
        at--;
      }
      if (total - before >= _chapterWords) starts.add(at);
    }
    before += counts[i];
  }
  if (starts.length < 2) return const [];
  return [
    for (final s in starts)
      ArticlePart(s, _opening(blocks[s]), firstWords(blocks.skip(s).firstWhere((b) => b.speakable, orElse: () => blocks[s]).text)),
  ];
}

/// The first few words of [text], to call a part by.
String firstWords(String text) {
  final words = text.trim().split(RegExp(r'\s+'));
  return words.length <= 7 ? words.join(' ') : '${words.take(6).join(' ')}…';
}

/// What is read aloud in each of [parts] of [book], each block of it as [say]
/// puts it, or by its words alone.
List<String> articlePartTexts(Book book, List<ArticlePart> parts, {String Function(Block)? say}) {
  final blocks = book.sections.single.blocks;
  return [
    for (var p = 0; p < parts.length; p++)
      [
        for (final b in blocks.sublist(parts[p].block, p + 1 < parts.length ? parts[p + 1].block : blocks.length))
          if (b.speakable && b.text.trim().isNotEmpty) say?.call(b) ?? b.text.trim(),
      ].join('\n\n'),
  ];
}

/// [book] with [parts] as its chapters. The book as it is (the same object)
/// when it has chapters already, or is not the text the parts were cut from.
Book withArticleParts(Book book, List<ArticlePart> parts) {
  if (book.sections.length != 1 || parts.length < 2 || parts.first.block != 0) return book;
  final blocks = book.sections.single.blocks;
  for (var i = 0; i < parts.length; i++) {
    final p = parts[i];
    if (p.block >= blocks.length || _opening(blocks[p.block]) != p.opens) return book;
    if (i > 0 && p.block <= parts[i - 1].block) return book;
  }
  return _cut(book, [for (final p in parts) p.block], [for (final p in parts) p.title]);
}
