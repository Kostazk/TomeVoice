import '../model.dart';
import '../segment.dart';

/// Words an article needs before it is cut into chapters: some six minutes
/// of reading. A shorter one is read in one go, and a list of parts only
/// stands in its way.
const articleChapterWords = 1200;

/// Words one with no headings of its own needs before it is given chapters:
/// some fifteen minutes. Its writer cut it nowhere, so only one too long for
/// a sitting is cut for them.
const articlePartsWords = 2500;

/// Whether [text] is nothing but how long an article takes to read, with or
/// without its date ("4 Dec 2025 - 12:03am 7 mins"). Some sites set it as a
/// heading; it heads nothing.
bool isDateline(String text) =>
    text.length <= 80 && _minutes.hasMatch(text) && _dateWords(text.toLowerCase().replaceAll(_minutes, ' ')).every(_ofDate);

/// Which of [texts], the lines and paragraphs of an article in order, are
/// nothing but its date ("23 December 2026, 02:16 GMT"), over the text on
/// many sites. Only as it opens, a day and not a month or a year, which can
/// be what a part is about; and none of a diary's, which has more of them.
Set<int> openingDates(List<String> texts) {
  final found = <int>{};
  for (var i = 0; i < texts.length && i < 8; i++) {
    if (_isDay(texts[i])) {
      found.add(i);
    } else if (countWords(texts[i]) >= 20) {
      break;
    }
  }
  if (found.isEmpty || texts.skip(found.last + 1).any(_isDay)) return const {};
  return found;
}

bool _isDay(String text) {
  if (text.length > 80 || !_year.hasMatch(text)) return false;
  final words = _dateWords(text.toLowerCase()).toList();
  if (!words.every(_ofDate)) return false;
  return _numericDay.hasMatch(text) || (words.any(_isMonth) && words.any(_dayOfMonth.hasMatch));
}

Iterable<String> _dateWords(String text) => text.split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((w) => w.isNotEmpty);

bool _ofDate(String word) => _number.hasMatch(word) || _aroundDates.contains(word) || _isMonth(word);

bool _isMonth(String word) => _months.contains(word) || _greekMonth.hasMatch(word);

final _minutes = RegExp(
  r'\b\d{1,3}[\s-]*(min(ute)?s?|minuten|minutos|minuti|λεπτ(ά|ό|α))(?![\p{L}\p{N}])',
  caseSensitive: false,
  unicode: true,
);
final _year = RegExp(r'(?<!\d)(19|20)\d\d(?!\d)');
final _number = RegExp(r'^\d{1,4}(st|nd|rd|th|er|η|ης|am|pm)?$');
final _dayOfMonth = RegExp(r'^(0?[1-9]|[12]\d|3[01])(st|nd|rd|th|er|η|ης)?$');
final _numericDay = RegExp(r'(?<!\d)(\d{1,2}[./-]\d{1,2}[./-]\d{4}|\d{4}[./-]\d{1,2}[./-]\d{1,2})(?!\d)');
final _greekMonth = RegExp(
  r'^((ιανουαρ|φεβρουαρ|μαρτ|απριλ|μα|ιουν|ιουλ|αυγούστ|σεπτεμβρ|οκτωβρ|νοεμβρ|δεκεμβρ)(ίου|ιου|ΐου|ου)|'
  r'ιαν|φεβ|μαρ|μάρ|απρ|μαΐ|μάι|ιουν|ιούν|ιουλ|ιούλ|αυγ|αύγ|σεπ|οκτ|νοε|νοέ|δεκ)$',
);

/// The months in English, French, German, Spanish, Italian and Portuguese.
final _months = {
  ...'jan feb mar apr may jun jul aug sep sept oct nov dec january february march april june july august september'
          ' october november december'
      .split(' '),
  ...'janvier février fevrier mars avril mai juin juillet août aout septembre octobre novembre décembre decembre'.split(' '),
  ...'januar februar märz juni juli oktober dezember'.split(' '),
  ...'enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre'.split(' '),
  ...'gennaio febbraio aprile maggio giugno luglio settembre ottobre dicembre'.split(' '),
  ...'janeiro fevereiro março maio junho julho setembro outubro novembro dezembro'.split(' '),
};

/// What stands round a date, in those languages and Greek.
final _aroundDates = {
  ...'am pm gmt utc bst est edt et pst pdt cet eet on at of to a read reading listen time long updated published posted last'
          ' modified first date'
      .split(' '),
  ...'mon monday tue tues tuesday wed wednesday thu thur thurs thursday fri friday sat saturday sun sunday'.split(' '),
  ...'le à de lecture temps publié mis jour lundi mardi mercredi jeudi vendredi samedi dimanche'.split(' '),
  ...'der den vom um uhr lesezeit lesedauer ca stand montag dienstag mittwoch donnerstag freitag samstag sonntag'.split(' '),
  ...'el del las tiempo lectura publicado lunes martes miércoles jueves viernes sábado domingo'.split(' '),
  ...'il di ore tempo lettura pubblicato lunedì martedì mercoledì giovedì venerdì sabato domenica'.split(' '),
  ...'leitura às em segunda terça quarta quinta sexta feira'.split(' '),
  ...'δευτέρα τρίτη τετάρτη πέμπτη παρασκευή σάββατο κυριακή ανάγνωση ανάγνωσης χρόνος στις ώρα πμ μμ π μ'
          ' δημοσίευση δημοσιεύτηκε δημοσιεύθηκε ενημέρωση ενημερώθηκε τελευταία ημερομηνία'
      .split(' '),
};

/// Whether [text], set as a heading, is a passage of the text and no name of
/// a part: some sites set what they quote, or an article's first words, so.
bool isPassage(String text) {
  final words = countWords(text);
  return words > 45 || (words > 20 && RegExp(r'[.…]["”’»)]*\s*$').hasMatch(text));
}

/// Where an article's opening stands twice in a row among its paragraphs
/// ([texts]), as on a page that holds a preview of it before the whole: from
/// which of them up to which is the first time; null when it stands once.
/// The last of a preview may be cut short.
({int from, int to})? repeatedOpening(List<String> texts) {
  for (var from = 0; from < texts.length && from < 6; from++) {
    if (countWords(texts[from]) < 20) continue;
    final to = texts.indexOf(texts[from], from + 1);
    final n = to - from;
    if (to < 0 || to + n > texts.length) return null;
    for (var i = 1; i < n; i++) {
      final once = texts[from + i], again = texts[to + i];
      final cut = i == n - 1 && again.startsWith(once.replaceFirst(_cutShort, ''));
      if (once != again && !cut) return null;
    }
    return (from: from, to: to);
  }
  return null;
}

final _cutShort = RegExp(r'\s*(…|\.\.\.)\s*$');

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
    if (b.role == BlockRole.heading && words >= _chapterWords && !isDateline(b.text) && !isPassage(b.text)) {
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
const _partWords = 650;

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
  if (book.sections.length != 1 || book.toc.length > 1 || book.wordCount < articlePartsWords) return const [];
  final blocks = book.sections.single.blocks;
  final counts = [for (final b in blocks) b.speakable ? countWords(b.text) : 0];
  final total = counts.fold(0, (a, b) => a + b);
  final wanted = (total / _partWords).round();
  if (wanted < 2) return const [];
  final starts = <int>[0];
  var before = 0;
  for (var i = 0; i < blocks.length && starts.length < wanted; i++) {
    // A line on its own (a caption, a break, a quotation's source) is no
    // place to start; nor is the middle of a box.
    if (blocks[i].look.box == 0 &&
        before >= total * starts.length / wanted && counts[i] >= 25 && blocks[i].role != BlockRole.heading) {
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
  final starts = <int>[0];
  for (final p in parts.skip(1)) {
    // Sooner than it was, when something before it has gone ([mendArticle]).
    var at = p.block < blocks.length ? p.block : blocks.length - 1;
    while (at > starts.last && _opening(blocks[at]) != p.opens) {
      at--;
    }
    if (at <= starts.last || p.block - at > _mendedAtMost) return book;
    starts.add(at);
  }
  return _cut(book, starts, [for (final p in parts) p.title]);
}

/// [book], cut into [parts] when it was not [articlePartsWords] long, whole
/// again; the book as it is (the same object) when it is long enough, or its
/// chapters are others.
Book withoutArticleParts(Book book, List<ArticlePart> parts) {
  final cut = book.sections;
  if (book.wordCount >= articlePartsWords || cut.length < 2 || cut.length != parts.length) return book;
  for (var i = 0; i < cut.length; i++) {
    if (cut[i].title != parts[i].title) return book;
  }
  return book.copyWith(
    sections: [
      Section(
        id: cut.first.id,
        index: 0,
        title: book.metadata.title,
        href: cut.first.href,
        blocks: [for (final s in cut) ...s.blocks],
      ),
    ],
    toc: [TocEntry(title: book.metadata.title, sectionIndex: 0)],
  );
}

/// The most blocks [mendArticle] takes from the top of an article.
const _mendedAtMost = 20;

/// The widest and tallest a picture is that is only a face or a sign.
const _tiny = 120;

/// Whether a picture of [width] by [height] is no picture of an article's but
/// a writer's face beside the byline, or a site's sign: small, and about as
/// wide as it is tall.
bool isTinyPicture(int? width, int? height) =>
    width != null &&
    height != null &&
    width > 0 &&
    height > 0 &&
    width <= _tiny &&
    height <= _tiny &&
    width * 4 >= height * 3 &&
    height * 4 >= width * 3;

/// Article [book], kept before what stands round an article was told from it
/// as well as now, without its writer's face, the line that says when it is
/// from and how long it takes, a first copy of how it opens
/// ([repeatedOpening]), and the name of their account under it. Its
/// cover, if that was the face, is its first picture now, or none. The book
/// as it is (the same object) when there is nothing to take off.
Book mendArticle(Book book) {
  if (book.sections.isEmpty) return book;
  final first = book.sections.first.blocks;
  final off = <Block>{};
  for (final b in first.take(8)) {
    if (isDateline(b.text) || (b.isImage && isTinyPicture(b.imageWidth, b.imageHeight))) off.add(b);
  }
  final said = [for (final b in first) if (b.speakable) b];
  off.addAll([for (final i in openingDates([for (final b in said) b.text])) said[i]]);
  final read = [for (final b in said) if (b.role != BlockRole.heading) b];
  if (repeatedOpening([for (final b in read) b.text]) case (:final from, :final to) when to - from <= _mendedAtMost - 8) {
    off.addAll(first.sublist(first.indexOf(read[from]), first.indexOf(read[to])));
  }
  final last = book.sections.last.blocks;
  // With the sign of the site the account is on, before it or after.
  final end = last.length > 3 ? last.sublist(last.length - 2) : const <Block>[];
  if (end.any(_isAccount) && end.every((b) => b.isImage || _isAccount(b))) {
    off.addAll(end);
  } else if (end.isNotEmpty && _isAccount(end.last)) {
    off.add(end.last);
  }
  final title = isDateline(book.sections.first.title ?? '');
  final cover = book.metadata.cover;
  final pictures = [for (final s in book.sections) ...s.blocks.where((b) => b.isImage)];
  final face = cover != null && pictures.any((b) => b.image == cover && isTinyPicture(b.imageWidth, b.imageHeight));
  if (off.isEmpty && !title && !face) return book;
  final sections = [
    for (final s in book.sections)
      Section(
        id: s.id,
        index: s.index,
        title: title && s.index == 0 ? book.metadata.title : s.title,
        href: s.href,
        blocks: off.isEmpty ? s.blocks : [for (final b in s.blocks) if (!off.contains(b)) b],
      ),
  ];
  if (sections.any((s) => s.blocks.isEmpty)) return book;
  final m = book.metadata;
  return book.copyWith(
    sections: sections,
    toc: !title
        ? null
        : [
            for (final t in book.toc)
              isDateline(t.title) ? TocEntry(title: m.title, sectionIndex: t.sectionIndex) : t,
          ],
    wordCount: book.wordCount - off.fold(0, (n, b) => n + (b.isImage ? 0 : countWords(b.text))),
    metadata: !face
        ? null
        : BookMetadata(
            title: m.title,
            authors: m.authors,
            language: m.language,
            publisher: m.publisher,
            publicationDate: m.publicationDate,
            identifier: m.identifier,
            cover: pictures.where((b) => !off.contains(b) && !isTinyPicture(b.imageWidth, b.imageHeight)).firstOrNull?.image,
            description: m.description,
            series: m.series,
            seriesIndex: m.seriesIndex,
          ),
  );
}

/// Whether [b] is only the name of an account, and a link to it.
bool _isAccount(Block b) {
  final name = b.text.trim().replaceFirst('@', '');
  if (!_accountName.hasMatch(name) || b.links.length != 1) return false;
  final to = Uri.tryParse(b.links.single.href);
  final path = to?.pathSegments.where((s) => s.isNotEmpty).toList() ?? const <String>[];
  return path.length == 1 && path.single.toLowerCase().replaceFirst('@', '') == name.toLowerCase();
}

final _accountName = RegExp(r'^[A-Za-z0-9_.]{2,30}$');
