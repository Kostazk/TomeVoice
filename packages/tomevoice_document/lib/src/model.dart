/// Contract A — the Document Model.
///
/// Every input format is normalised into one linear, addressable stream of
/// text. The reader renders it. The speech engine consumes it. Neither knows
/// what an EPUB is. See docs/02 §2.4.
library;

import 'narration.dart';

enum SourceKind {
  epub,
  text,
  markdown,
  html,
  pdf,
  docx,

  /// Word 97-2003.
  doc,
  rtf,
  odt,
  fb2,
  mobi,

  /// A scanned book, read by its hidden text layer.
  djvu,

  /// A web novel, its chapters fetched from a site.
  web,

  /// An audiobook the reader already had (MP3, M4B, OPUS…): played, not
  /// read; its files and chapters are the app's (audiobook.dart).
  audiobook,
  /// A comic book (CBZ, CBR, CBT): its pages are pictures (formats/comic.dart).
  comic,
  unknown,
}

enum BlockRole {
  heading,
  paragraph,
  listItem,
  quote,
  caption,
  footnote,
  table,
  code,
  pageNumber,
  runningHeader,
  figure,
  math,

  /// A table shown in its rows and columns ([BlockLook.cells]). A book's
  /// [table] is its rows, one after another, read out as text.
  grid,
}

/// Roles the speech scheduler skips unless the user turns them back on.
const Set<BlockRole> defaultSkippedRoles = {
  BlockRole.footnote,
  BlockRole.pageNumber,
  BlockRole.runningHeader,
  BlockRole.caption,
  BlockRole.figure,
  BlockRole.grid,
};

sealed class Anchor {
  const Anchor();

  Map<String, Object?> toJson();

  static Anchor fromJson(Map<String, Object?> json) {
    switch (json['kind'] as String?) {
      case 'epub':
        return EpubAnchor(json['cfi'] as String? ?? '');
      case 'offset':
        return OffsetAnchor(
          json['start'] as int? ?? 0,
          json['end'] as int? ?? 0,
        );
      case 'page':
        return PageAnchor(json['page'] as int? ?? 0);
      default:
        return OffsetAnchor(0, 0);
    }
  }
}

class EpubAnchor extends Anchor {
  const EpubAnchor(this.cfi);
  final String cfi;

  @override
  Map<String, Object?> toJson() => {'kind': 'epub', 'cfi': cfi};
}

/// A place in a PDF: the 0-based page a block starts on.
class PageAnchor extends Anchor {
  const PageAnchor(this.page);
  final int page;

  @override
  Map<String, Object?> toJson() => {'kind': 'page', 'page': page};
}

class OffsetAnchor extends Anchor {
  const OffsetAnchor(this.start, this.end);
  final int start;
  final int end;

  @override
  Map<String, Object?> toJson() => {
        'kind': 'offset',
        'start': start,
        'end': end,
      };
}

class WordSpan {
  const WordSpan(this.start, this.end);
  final int start;
  final int end;

  String of(String text) => text.substring(start, end);

  Map<String, Object?> toJson() => {'start': start, 'end': end};

  static WordSpan fromJson(Map<String, Object?> json) => WordSpan(
        json['start'] as int? ?? 0,
        json['end'] as int? ?? 0,
      );
}

/// A stretch of text as character offsets, end exclusive.
typedef TextStretch = ({int start, int end});

/// A stretch of a block's text that leads to a page on the web; or the number
/// of a note, to the block here that the note begins ([noteOf]).
typedef TextLink = ({int start, int end, String href});

/// The id of the block that the note begins which [link] is the number of;
/// null for a link to the web.
String? noteOf(TextLink link) => link.href.startsWith('#') ? link.href.substring(1) : null;

class Sentence {
  const Sentence({
    required this.startOffset,
    required this.endOffset,
    required this.words,
    this.silent = const [],
  });

  final int startOffset;
  final int endOffset;
  final List<WordSpan> words;

  /// Stretches of this sentence that are shown but not spoken: a footnote
  /// marker ("house.¹"). Offsets in the block's text, like [startOffset],
  /// in order. The voice treats each one as a pronunciation rule whose
  /// replacement is nothing (see `spokenText`).
  final List<TextStretch> silent;

  String of(String blockText) =>
      blockText.substring(startOffset, endOffset);

  bool get isEmpty => startOffset >= endOffset;

  Map<String, Object?> toJson() => {
        'start': startOffset,
        'end': endOffset,
        'words': [for (final w in words) w.toJson()],
        if (silent.isNotEmpty) 'silent': _flat(silent),
      };

  static Sentence fromJson(Map<String, Object?> json) => Sentence(
        startOffset: json['start'] as int? ?? 0,
        endOffset: json['end'] as int? ?? 0,
        words: [
          for (final w in (json['words'] as List? ?? const []))
            WordSpan.fromJson(Map<String, Object?>.from(w as Map)),
        ],
        silent: _stretches(json['silent']),
      );
}

/// [start, end, start, end, ...]: how stretches are stored.
List<int> _flat(Iterable<TextStretch> stretches) => [
      for (final r in stretches) ...[r.start, r.end],
    ];

/// Stretches from their stored form; anything else (absent, as in books
/// stored before there were any) is none.
List<TextStretch> _stretches(Object? flat) {
  if (flat is! List || flat.length < 2) return const [];
  return [
    for (var i = 0; i + 1 < flat.length; i += 2)
      if (flat[i] is int && flat[i + 1] is int) (start: flat[i] as int, end: flat[i + 1] as int),
  ];
}

/// How a block is set on the page beyond what its [BlockRole] says: what its
/// list puts before it, what it stands in, a table's cells. All of it is
/// shown and none of it said.
class BlockLook {
  const BlockLook({
    this.mark,
    this.depth = 0,
    this.quoted = false,
    this.box = 0,
    this.boxTitle = false,
    this.cells = const [],
    this.heads = 0,
  });

  static const plain = BlockLook();

  /// What stands before an item of a list: "•", or its number ("3.").
  final String? mark;

  /// How many lists it is in, one inside another.
  final int depth;

  /// Whether it is in a quotation, whatever else it is.
  final bool quoted;

  /// The box it is in, set apart from the text around it: a number from 1,
  /// the same for all that is in one; 0 for none.
  final int box;

  /// Whether it is what its box is called ("Key points"): no heading, as it
  /// heads nothing past the box.
  final bool boxTitle;

  /// A [BlockRole.grid]'s rows, all as long, and how many of the first are
  /// what its columns are called.
  final List<List<String>> cells;
  final int heads;

  bool get isPlain => mark == null && depth == 0 && !quoted && box == 0 && !boxTitle && cells.isEmpty;

  Map<String, Object?> toJson() => {
        if (mark != null) 'm': mark,
        if (depth > 0) 'd': depth,
        if (quoted) 'q': 1,
        if (box > 0) 'b': box,
        if (boxTitle) 't': 1,
        if (cells.isNotEmpty) 'c': cells,
        if (heads > 0) 'h': heads,
      };

  static BlockLook fromJson(Object? json) => json is! Map
      ? plain
      : BlockLook(
          mark: json['m'] as String?,
          depth: json['d'] as int? ?? 0,
          quoted: json['q'] == 1,
          box: json['b'] as int? ?? 0,
          boxTitle: json['t'] == 1,
          cells: [
            for (final row in (json['c'] as List? ?? const []))
              if (row is List) [for (final cell in row) '$cell'],
          ],
          heads: json['h'] as int? ?? 0,
        );
}

class Block {
  const Block({
    required this.id,
    required this.role,
    required this.text,
    required this.sentences,
    required this.anchor,
    this.language,
    this.image,
    this.imageWidth,
    this.imageHeight,
    this.links = const [],
    this.look = BlockLook.plain,
  });

  final String id;
  final BlockRole role;
  final String text;
  final List<Sentence> sentences;
  final Anchor anchor;
  final String? language;

  /// For a [BlockRole.figure]: the image's path inside the source file
  /// (e.g. `OEBPS/Images/map.jpg`), and its pixel size so the reader can
  /// reserve the right space before the picture loads.
  final String? image;
  final int? imageWidth;
  final int? imageHeight;

  /// The words of it that lead to a page on the web or to a note, in order. A
  /// [BlockRole.figure] with one stands for what is there: a video.
  final List<TextLink> links;

  final BlockLook look;

  bool get isImage => image != null;

  /// This block as a [role] (a first line that repeats its chapter's title
  /// becomes that chapter's heading).
  Block withRole(BlockRole role) => _with(role: role);

  /// This block with [links] in place of its own.
  Block withLinks(List<TextLink> links) => _with(links: links);

  /// This block set as [look] says.
  Block withLook(BlockLook look) => _with(look: look);

  Block withImageSize(int width, int height) => _with(imageWidth: width, imageHeight: height);

  Block _with({BlockRole? role, List<TextLink>? links, BlockLook? look, int? imageWidth, int? imageHeight}) => Block(
        id: id,
        role: role ?? this.role,
        text: text,
        sentences: sentences,
        anchor: anchor,
        language: language,
        image: image,
        imageWidth: imageWidth ?? this.imageWidth,
        imageHeight: imageHeight ?? this.imageHeight,
        links: links ?? this.links,
        look: look ?? this.look,
      );

  bool get speakable =>
      text.isNotEmpty && !defaultSkippedRoles.contains(role);

  Map<String, Object?> toJson() => {
        'id': id,
        'role': role.name,
        'text': text,
        // Flat [start, end, start, end, ...]. Word spans are not stored:
        // nothing reads them back, and they were most of a 15 MB file.
        'sb': [
          for (final s in sentences) ...[s.startOffset, s.endOffset],
        ],
        // Silent stretches of every sentence, in the same flat form; left
        // out when there are none, which is nearly every block.
        if (sentences.any((s) => s.silent.isNotEmpty))
          'sl': _flat(sentences.expand((s) => s.silent)),
        'anchor': anchor.toJson(),
        if (language != null) 'language': language,
        if (image != null) 'img': image,
        if (imageWidth != null) 'iw': imageWidth,
        if (imageHeight != null) 'ih': imageHeight,
        if (links.isNotEmpty) 'ln': [for (final l in links) [l.start, l.end, l.href]],
        if (!look.isPlain) 'lk': look.toJson(),
      };

  static Block fromJson(Map<String, Object?> json) => Block(
        id: json['id'] as String? ?? '',
        role: BlockRole.values.firstWhere(
          (r) => r.name == json['role'],
          orElse: () => BlockRole.paragraph,
        ),
        text: json['text'] as String? ?? '',
        sentences: _sentencesFromJson(json),
        anchor: Anchor.fromJson(
          Map<String, Object?>.from(json['anchor'] as Map? ?? const {}),
        ),
        language: json['language'] as String?,
        image: json['img'] as String?,
        imageWidth: json['iw'] as int?,
        imageHeight: json['ih'] as int?,
        links: [
          for (final l in (json['ln'] as List? ?? const []))
            if (l is List && l.length == 3) (start: l[0] as int, end: l[1] as int, href: l[2] as String),
        ],
        look: BlockLook.fromJson(json['lk']),
      );
}

List<Sentence> _sentencesFromJson(Map<String, Object?> json) {
  final flat = json['sb'];
  if (flat is List) {
    final silent = _stretches(json['sl']);
    return [
      for (var i = 0; i + 1 < flat.length; i += 2)
        Sentence(
          startOffset: flat[i] as int,
          endOffset: flat[i + 1] as int,
          words: const [],
          silent: silent.isEmpty
              ? const []
              : [
                  for (final r in silent)
                    if (r.start >= (flat[i] as int) && r.end <= (flat[i + 1] as int)) r,
                ],
        ),
    ];
  }
  // Libraries written before the compact form.
  return [
    for (final s in (json['sentences'] as List? ?? const []))
      Sentence.fromJson(Map<String, Object?>.from(s as Map)),
  ];
}

class TocEntry {
  const TocEntry({
    required this.title,
    required this.sectionIndex,
    this.href,
  });

  final String title;
  final int sectionIndex;
  final String? href;

  Map<String, Object?> toJson() => {
        'title': title,
        'sectionIndex': sectionIndex,
        if (href != null) 'href': href,
      };

  static TocEntry fromJson(Map<String, Object?> json) => TocEntry(
        title: json['title'] as String? ?? '',
        sectionIndex: json['sectionIndex'] as int? ?? 0,
        href: json['href'] as String?,
      );
}

class Section {
  const Section({
    required this.id,
    required this.index,
    required this.blocks,
    this.title,
    this.href,
  });

  final String id;
  final int index;
  final String? title;
  final String? href;
  final List<Block> blocks;

  String get displayTitle {
    if (title != null && title!.trim().isNotEmpty) return title!;
    for (final b in blocks) {
      if (b.role == BlockRole.heading && b.text.isNotEmpty) return b.text;
    }
    return 'Section ${index + 1}';
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'index': index,
        if (title != null) 'title': title,
        if (href != null) 'href': href,
        'blocks': [for (final b in blocks) b.toJson()],
      };

  static Section fromJson(Map<String, Object?> json) => Section(
        id: json['id'] as String? ?? '',
        index: json['index'] as int? ?? 0,
        title: json['title'] as String?,
        href: json['href'] as String?,
        blocks: [
          for (final b in (json['blocks'] as List? ?? const []))
            Block.fromJson(Map<String, Object?>.from(b as Map)),
        ],
      );
}

class BookMetadata {
  const BookMetadata({
    required this.title,
    this.authors = const [],
    this.language,
    this.publisher,
    this.publicationDate,
    this.identifier,
    this.cover,
    this.description,
    this.series,
    this.seriesIndex,
  });

  final String title;
  final List<String> authors;
  final String? language;
  final String? publisher;
  final String? publicationDate;
  final String? identifier;

  /// Path of the cover image inside the source file, when it has one.
  final String? cover;

  /// The blurb: an EPUB's dc:description, a web novel's summary.
  final String? description;

  /// The series the book says it belongs to (an EPUB's calibre:series or
  /// belongs-to-collection, an FB2's sequence), and its number there.
  final String? series;
  final double? seriesIndex;

  String get authorLine => authors.join(', ');

  BookMetadata copyWith({
    String? title,
    List<String>? authors,
    String? language,
  }) =>
      BookMetadata(
        title: title ?? this.title,
        authors: authors ?? this.authors,
        language: language ?? this.language,
        publisher: publisher,
        publicationDate: publicationDate,
        identifier: identifier,
        cover: cover,
        description: description,
        series: series,
        seriesIndex: seriesIndex,
      );

  Map<String, Object?> toJson() => {
        'title': title,
        'authors': authors,
        if (language != null) 'language': language,
        if (publisher != null) 'publisher': publisher,
        if (publicationDate != null) 'publicationDate': publicationDate,
        if (identifier != null) 'identifier': identifier,
        if (cover != null) 'cover': cover,
        if (description != null) 'description': description,
        if (series != null) 'series': series,
        if (seriesIndex != null) 'seriesIndex': seriesIndex,
      };

  static BookMetadata fromJson(Map<String, Object?> json) => BookMetadata(
        title: json['title'] as String? ?? 'Untitled',
        authors: [
          for (final a in (json['authors'] as List? ?? const [])) a.toString(),
        ],
        language: json['language'] as String?,
        publisher: json['publisher'] as String?,
        publicationDate: json['publicationDate'] as String?,
        identifier: json['identifier'] as String?,
        cover: json['cover'] as String?,
        description: json['description'] as String?,
        series: json['series'] as String?,
        seriesIndex: (json['seriesIndex'] as num?)?.toDouble(),
      );
}

class Book {
  const Book({
    required this.id,
    required this.metadata,
    required this.sections,
    required this.toc,
    required this.source,
    this.sourceName,
    this.wordCount = 0,
    this.narration,
  });

  final String id;
  final BookMetadata metadata;
  final List<Section> sections;
  final List<TocEntry> toc;
  final SourceKind source;
  final String? sourceName;
  final int wordCount;

  /// The book's own recorded narration (an EPUB 3's media overlays), when
  /// it brings one.
  final Narration? narration;

  bool get isEmpty =>
      sections.every((s) => s.blocks.every((b) => b.text.isEmpty));

  Book copyWith({
    BookMetadata? metadata,
    List<Section>? sections,
    List<TocEntry>? toc,
    int? wordCount,
  }) =>
      Book(
        id: id,
        metadata: metadata ?? this.metadata,
        sections: sections ?? this.sections,
        toc: toc ?? this.toc,
        source: source,
        sourceName: sourceName,
        wordCount: wordCount ?? this.wordCount,
        narration: narration,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'metadata': metadata.toJson(),
        'sections': [for (final s in sections) s.toJson()],
        'toc': [for (final t in toc) t.toJson()],
        'source': source.name,
        if (sourceName != null) 'sourceName': sourceName,
        'wordCount': wordCount,
        if (narration != null) 'narration': narration!.toJson(),
      };

  static Book fromJson(Map<String, Object?> json) => Book(
        id: json['id'] as String? ?? '',
        metadata: BookMetadata.fromJson(
          Map<String, Object?>.from(json['metadata'] as Map? ?? const {}),
        ),
        sections: [
          for (final s in (json['sections'] as List? ?? const []))
            Section.fromJson(Map<String, Object?>.from(s as Map)),
        ],
        toc: [
          for (final t in (json['toc'] as List? ?? const []))
            TocEntry.fromJson(Map<String, Object?>.from(t as Map)),
        ],
        source: SourceKind.values.firstWhere(
          (k) => k.name == json['source'],
          orElse: () => SourceKind.unknown,
        ),
        sourceName: json['sourceName'] as String?,
        wordCount: json['wordCount'] as int? ?? 0,
        narration: Narration.fromJson(json['narration']),
      );
}

/// One sentence the scheduler can speak, with enough address to resume.
class Speakable {
  const Speakable({
    required this.sectionIndex,
    required this.blockIndex,
    required this.sentenceIndex,
    required this.text,
    required this.role,
    required this.blockId,
    this.silent = const [],
  });

  final int sectionIndex;
  final int blockIndex;
  final int sentenceIndex;
  final String text;
  final BlockRole role;
  final String blockId;

  /// Stretches of [text] that are shown but not spoken, as offsets in
  /// [text] itself. `spokenText(text, silent)` is what the voice is given.
  final List<TextStretch> silent;

  int get linearIndex =>
      (sectionIndex * 1000000) + (blockIndex * 1000) + sentenceIndex;
}

class ReadingCursor {
  const ReadingCursor({
    this.sectionIndex = 0,
    this.blockIndex = 0,
    this.sentenceIndex = 0,
  });

  final int sectionIndex;
  final int blockIndex;
  final int sentenceIndex;

  static const zero = ReadingCursor();

  Map<String, Object?> toJson() => {
        'sectionIndex': sectionIndex,
        'blockIndex': blockIndex,
        'sentenceIndex': sentenceIndex,
      };

  static ReadingCursor fromJson(Map<String, Object?> json) => ReadingCursor(
        sectionIndex: json['sectionIndex'] as int? ?? 0,
        blockIndex: json['blockIndex'] as int? ?? 0,
        sentenceIndex: json['sentenceIndex'] as int? ?? 0,
      );

  ReadingCursor copyWith({
    int? sectionIndex,
    int? blockIndex,
    int? sentenceIndex,
  }) =>
      ReadingCursor(
        sectionIndex: sectionIndex ?? this.sectionIndex,
        blockIndex: blockIndex ?? this.blockIndex,
        sentenceIndex: sentenceIndex ?? this.sentenceIndex,
      );
}

/// Thrown when the file is encrypted. DRM is permanently out of scope.
class EncryptedDocumentException implements Exception {
  const EncryptedDocumentException(this.message);
  final String message;
  @override
  String toString() => message;
}

class UnsupportedDocumentException implements Exception {
  const UnsupportedDocumentException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ParseException implements Exception {
  const ParseException(this.message);
  final String message;
  @override
  String toString() => message;
}
