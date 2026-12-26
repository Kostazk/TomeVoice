import 'dart:convert';

import 'package:xml/xml.dart';

import 'article.dart' show plainTextOf;
import 'html_tree.dart' show parseHtml;

// Lists of things to read that someone keeps online: a JSON Feed each
// (https://www.jsonfeed.org/version/1.1), and an OPML file that names them.
// What a list can say beyond a feed (its sections, how long a piece is, who
// speaks for it) is under "_anagnost", every bit of it optional, so that any
// JSON Feed is a list. All of it is someone else's words: shown as they are,
// never as anything but text.

/// A file that is not a list, in words for the reader.
class ListProblem implements Exception {
  const ListProblem(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What a list's address leads to: a list, or a file that names some.
sealed class ReadingFile {}

/// The lists an OPML file names, each once, in its order.
class ReadingIndex extends ReadingFile {
  ReadingIndex(this.lists);

  final List<({Uri address, String title})> lists;
}

/// One thing to read.
class ReadingPiece {
  const ReadingPiece({
    required this.id,
    required this.url,
    required this.title,
    this.byline,
    this.why = '',
    this.venue,
    this.published,
    this.minutes,
    this.label,
    this.paywalled,
    this.optional = false,
    this.endorsed = false,
    this.endorsedBy,
    this.evidence = const [],
  });

  final String id;
  final Uri url;
  final String title;
  final String? byline;

  /// Why it is on the list, in its keeper's words.
  final String why;
  final String? venue;

  /// When it came out, as the list puts it ("Fall 2026").
  final String? published;
  final int? minutes;

  /// What the list calls it: "Essay", "Must".
  final String? label;

  /// Whether it has to be paid for; null when the list does not say.
  final bool? paywalled;
  final bool optional;
  final bool endorsed;

  /// Who speaks for it, and where they do.
  final String? endorsedBy;
  final List<({String title, Uri url})> evidence;

  /// The site it is on.
  String get site => bareHost(url.host);

  /// Whether its page has it to be read. One that must be paid for does not,
  /// and a book's is most often its publisher's: those are for the browser.
  bool get readable => paywalled != true && label?.toLowerCase() != 'book';
}

/// A part of a list: a week, a unit; one with no title for what is in none.
class ReadingSection {
  const ReadingSection({required this.id, this.title = '', this.note = '', this.pieces = const []});

  final String id;
  final String title;
  final String note;
  final List<ReadingPiece> pieces;
}

class ReadingList extends ReadingFile {
  ReadingList({required this.title, this.description = '', this.sections = const []});

  final String title;
  final String description;

  /// In the order the list shows them.
  final List<ReadingSection> sections;

  Iterable<ReadingPiece> get pieces => sections.expand((s) => s.pieces);
}

/// What [body], the file at [from], is. It is told by what is in it, whatever
/// the server or another file calls it. Throws [ListProblem].
ReadingFile readingFile(String body, Uri from) {
  final text = body.trim();
  if (text.startsWith('{')) {
    Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw const ListProblem('That file is damaged: it is not whole.');
    }
    return listOfJson(json, from);
  }
  if (!text.startsWith('<')) throw const ListProblem(_notAList);
  final XmlElement root;
  try {
    root = XmlDocument.parse(text).rootElement;
  } on XmlException {
    // A web page seldom is good XML.
    throw ListProblem(text.contains(RegExp('<html|<!doctype', caseSensitive: false))
        ? _aPage
        : 'That file is damaged: it is not whole.');
  }
  switch (root.name.local.toLowerCase()) {
    case 'opml':
      final seen = <String>{};
      final lists = [
        for (final o in root.descendantElements)
          if (o.name.local == 'outline')
            if (_web(_attribute(o, 'xmlUrl'), from) case final address? when seen.add('$address'))
              (address: address, title: _line(_attribute(o, 'title')) ?? _line(_attribute(o, 'text')) ?? address.host),
      ];
      if (lists.isEmpty) throw const ListProblem('That file names no lists.');
      return ReadingIndex(lists);
    case 'rss' || 'feed' || 'rdf':
      throw const ListProblem('That is a news feed (RSS). Reading lists are JSON feeds, or an OPML file of them.');
    case 'html':
      throw const ListProblem(_aPage);
  }
  throw const ListProblem(_notAList);
}

const _aPage = 'That is a web page, not a list. The address wanted is that of the list’s own file: '
    'it often ends in .opml or .json.';
const _notAList = 'There is no reading list at that address.';

/// The JSON Feed [json], from [from], as a list. Throws [ListProblem].
ReadingList listOfJson(Object? json, Uri from) {
  if (json is! Map || json['items'] is! List) throw const ListProblem(_notAList);
  final more = _map(json['_anagnost']);
  final bySection = <String, List<ReadingPiece>>{};
  final loose = <ReadingPiece>[];
  final sections = <String, ({String title, String note})>{};
  for (final s in _list(more['sections'])) {
    final id = _line(_map(s)['id']);
    if (id == null) continue;
    sections.putIfAbsent(id, () => (title: _line(_map(s)['title']) ?? '', note: _words(_map(s)['note'])));
  }
  final ids = <String>{};
  for (final item in json['items'] as List) {
    final piece = _piece(_map(item), from);
    if (piece == null || !ids.add(piece.id)) continue;
    final section = _line(_map(_map(item)['_anagnost'])['section']);
    (sections.containsKey(section) ? bySection[section!] ??= [] : loose).add(piece);
  }
  return ReadingList(
    title: _line(json['title']) ?? from.host,
    description: _words(json['description']),
    sections: [
      for (final MapEntry(key: id, value: s) in sections.entries)
        if (bySection.containsKey(id) || s.note.isNotEmpty)
          ReadingSection(id: id, title: s.title, note: s.note, pieces: bySection[id] ?? const []),
      if (loose.isNotEmpty) ReadingSection(id: '', title: sections.isEmpty ? '' : 'Others', pieces: loose),
    ],
  );
}

ReadingPiece? _piece(Map<Object?, Object?> item, Uri from) {
  // Its id is its address in many a feed.
  final url = _web(item['url'], from) ?? _web(item['external_url'], from) ?? _web(item['id'], null);
  if (url == null) return null;
  final more = _map(item['_anagnost']);
  final why = switch (item) {
    {'summary': final String s} when s.trim().isNotEmpty => _words(s),
    {'content_text': final String s} when s.trim().isNotEmpty => _words(s),
    {'content_html': final String s} => _words(plainTextOf(parseHtml(s))),
    _ => '',
  };
  final minutes = more['minutes'];
  final label = _line(more['label']);
  return ReadingPiece(
    id: _line('${item['id'] ?? ''}') ?? '$url',
    url: url,
    title: _line(item['title']) ?? _start(why) ?? url.host,
    byline: _line(more['byline']) ?? _byline(item['authors'] ?? [item['author']]),
    why: why,
    venue: _line(more['venue']),
    published: _line(more['published']) ?? (more.isEmpty ? _day(item['date_published']) : null),
    minutes: minutes is num && minutes > 0 && minutes < 10000 ? minutes.round() : null,
    // Its keeper's own code ("strand c") says nothing to a reader.
    label: label == null || label.length > 24 || RegExp(r'\b[A-Za-z]\b').hasMatch(label) ? null : label,
    paywalled: more['paywalled'] is bool ? more['paywalled'] as bool : null,
    optional: more['optional'] == true,
    endorsed: more['endorsed'] == true,
    endorsedBy: _words(more['endorsedBy']).isEmpty ? null : _words(more['endorsedBy']),
    evidence: [
      for (final e in _list(more['evidence']))
        if (_web(_map(e)['url'], from) case final at?) (title: _line(_map(e)['title']) ?? at.host, url: at),
    ],
  );
}

/// Who wrote it: up to four of them, and then how many more did.
String? _byline(Object? authors) {
  final names = [
    for (final a in _list(authors))
      if (_line(_map(a)['name']) case final name?) name,
  ];
  if (names.isEmpty) return null;
  if (names.length > 4) return '${names.take(3).join(', ')} and ${names.length - 3} others';
  return names.length == 1 ? names.single : '${names.take(names.length - 1).join(', ')} and ${names.last}';
}

/// [value] as the address of a web page, whole; null when it is none.
Uri? _web(Object? value, Uri? from) {
  if (value is! String || value.trim().isEmpty) return null;
  final at = Uri.tryParse(value.trim());
  final whole = at == null || from == null ? at : from.resolveUri(at);
  return whole != null && (whole.isScheme('https') || whole.isScheme('http')) && whole.host.isNotEmpty ? whole : null;
}

String? _attribute(XmlElement e, String name) {
  for (final a in e.attributes) {
    if (a.name.local.toLowerCase() == name.toLowerCase()) return a.value;
  }
  return null;
}

Map<Object?, Object?> _map(Object? o) => o is Map ? o : const {};
List<Object?> _list(Object? o) => o is List ? o : const [];

/// Marks that are not words: control characters, and those that turn the
/// direction of what follows them.
final _unseen = RegExp('[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F\u202A-\u202E\u2066-\u2069]');

/// [value] on one line; null when there is nothing on it.
String? _line(Object? value) {
  if (value is! String) return null;
  final s = value.replaceAll(_unseen, '').replaceAll(RegExp(r'\s+'), ' ').trim();
  return s.isEmpty ? null : (s.length > 400 ? '${s.substring(0, 400).trimRight()}…' : s);
}

/// [value] in its paragraphs. A feed of whole articles has their beginnings.
String _words(Object? value) {
  if (value is! String) return '';
  final s = value
      .replaceAll(_unseen, '')
      .replaceAll(RegExp(r'\r\n?'), '\n')
      .replaceAll(RegExp(r'[^\S\n]+'), ' ')
      .replaceAll(RegExp(r' ?\n ?'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  return s.length > 8000 ? '${s.substring(0, 8000).trimRight()}…' : s;
}

/// The first few words of [text], to call a piece by that has no title.
String? _start(String text) {
  final line = text.split('\n').first;
  if (line.isEmpty) return null;
  if (line.length <= 80) return line;
  final space = line.lastIndexOf(' ', 80);
  return '${line.substring(0, space > 30 ? space : 80)}…';
}

String? _day(Object? value) {
  final at = value is String ? DateTime.tryParse(value) : null;
  return at == null ? null : '${at.day} ${_months[at.month - 1]} ${at.year}';
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// [host] without the www. it may be written with.
String bareHost(String host) => host.startsWith('www.') ? host.substring(4) : host;

final _arxiv = RegExp(
  r'^(?:(?:www\.|export\.)?arxiv\.org/(?:abs|pdf|html)|(?:dx\.)?doi\.org/10\.48550/arxiv\.)/?'
  r'(\d{4}\.\d{4,5}(?:v\d+)?|[a-z-]+(?:\.[a-z]{2})?/\d{7}(?:v\d+)?)(?:\.pdf)?/?$',
  caseSensitive: false,
);

/// Where the words of [page] are, the best place first. Of a paper on arXiv
/// lists give the page that says what it is about; the whole of it is a page
/// as well, or else a file. Any other is where it is said to be.
List<Uri> wholeOf(Uri page) {
  final paper = _arxiv.firstMatch('${page.host}${page.path}')?[1];
  return paper == null
      ? [page]
      : [
          for (final kind in const ['html', 'pdf']) Uri.parse('https://arxiv.org/$kind/$paper'),
        ];
}
