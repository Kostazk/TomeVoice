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
  final sections = [
    for (var c = 0; c < starts.length; c++)
      Section(
        id: 's$c',
        index: c,
        title: c == 0 ? (whole.title ?? book.metadata.title) : whole.blocks[starts[c]].text,
        href: whole.href,
        blocks: whole.blocks.sublist(starts[c], c + 1 < starts.length ? starts[c + 1] : whole.blocks.length),
      ),
  ];
  return book.copyWith(
    sections: sections,
    toc: [for (final s in sections) TocEntry(title: s.displayTitle, sectionIndex: s.index)],
  );
}
