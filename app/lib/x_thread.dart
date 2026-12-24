import 'dart:convert';
import 'dart:math' as math;

import 'package:tomevoice_document/tomevoice_document.dart' show countWords;

import 'article.dart';

// A thread on X as an article: its writer's posts one after another, with
// their pictures, videos and the posts they quote. X shows its posts to no
// reader but its own, so they are had from FxTwitter's public service, which
// gives the whole thread whichever of its posts is asked for; when that
// cannot be reached, X's own service for showing a post on a page gives the
// words of the one post.

const _hosts = {
  'x.com', 'twitter.com', 'fxtwitter.com', 'vxtwitter.com', 'fixupx.com', 'fixvx.com', 'twittpr.com',
};

/// Which post on X [url] leads to; null for any other address.
String? xPostOf(Uri url) {
  final host = url.host.toLowerCase().replaceFirst(RegExp(r'^(www|mobile|m)\.'), '');
  if (!_hosts.contains(host)) return null;
  return RegExp(r'^/(?:i(?:/web)?|\w{1,15})/status(?:es)?/(\d{1,20})(?:/|$)').firstMatch(url.path)?[1];
}

/// Where the thread that post [id] is part of is had from.
Uri xThreadAddress(String id) => Uri.parse('https://api.fxtwitter.com/2/thread/$id');

/// Where X itself gives the words of post [id], and no more of it.
Uri xPostAddress(String id) =>
    Uri.https('publish.x.com', '/oembed', {'url': 'https://x.com/i/status/$id', 'omit_script': '1', 'lang': 'en'});

/// One post.
class XPost {
  const XPost({
    required this.id,
    required this.name,
    required this.handle,
    required this.text,
    this.at,
    this.language,
    this.pictures = const [],
    this.videos = const [],
    this.quoted,
    this.poll = const [],
    this.card,
    this.long,
    this.replyTo,
    this.avatar,
  });

  final String id;
  final String name;
  final String handle;
  final String text;
  final DateTime? at;
  final String? language;
  final List<({Uri url, String alt})> pictures;

  /// The still of each video; null for one with none.
  final List<Uri?> videos;
  final XPost? quoted;
  final List<String> poll;

  /// The page it links to, as X shows it.
  final ({Uri url, String title})? card;

  /// The article written on X itself that this post is.
  final XLong? long;

  /// The post it answers.
  final String? replyTo;
  final Uri? avatar;

  Uri get url => Uri.parse('https://x.com/${handle.isEmpty ? 'i' : handle}/status/$id');
}

/// An article written on X itself ("Articles"), as a page's body.
class XLong {
  const XLong({required this.title, required this.nodes});

  final String title;

  /// Its text and pictures in turn: a piece of XHTML, or a picture.
  final List<({String? html, Uri? picture})> nodes;
}

class XThread {
  const XThread({required this.posts, this.before = const [], this.broken = false});

  /// Its writer's posts, in order: one at least.
  final List<XPost> posts;

  /// What others said that the first of them answers.
  final List<XPost> before;

  /// Some of it is gone, or was not given.
  final bool broken;

  XPost get first => posts.first;
  int get pictures => posts.fold(0, (n, p) => n + p.pictures.length + (p.quoted?.pictures.length ?? 0));
}

Map<Object?, Object?>? _map(Object? o) => o is Map ? o : null;
List<Object?> _list(Object? o) => o is List ? o : const [];
String _string(Object? o) => o is String ? o : '';

Uri? _web(Object? o) {
  final u = o is String ? Uri.tryParse(o.trim()) : null;
  return u != null && (u.scheme == 'https' || u.scheme == 'http') && u.host.contains('.') ? u : null;
}

/// A picture on X at a size to read it at: as it was sent it can be many
/// times what a screen shows.
Uri _sized(Uri u) => u.host == 'pbs.twimg.com' && u.queryParameters.containsKey('name')
    ? u.replace(queryParameters: {...u.queryParameters, 'name': 'large'})
    : u;

XPost? _post(Object? o, {bool quoted = false}) {
  final m = _map(o);
  if (m == null || m['type'] == 'tombstone') return null;
  final id = _string(m['id']);
  final author = _map(m['author']);
  if (id.isEmpty || author == null) return null;
  final media = _map(m['media']);
  final card = _map(m['card']);
  final cardUrl = _web(card?['url']);
  final seconds = m['created_timestamp'];
  final external = _map(media?['external']);
  final handle = _string(author['screen_name']);
  final avatar = _web(author['avatar_url']);
  return XPost(
    id: id,
    name: _string(author['name']).trim().isEmpty ? '@$handle' : _string(author['name']).trim(),
    handle: handle,
    text: _string(m['text']),
    at: seconds is num ? DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000, isUtc: true) : null,
    language: RegExp(r'^[a-z]{2}$').hasMatch(_string(m['lang'])) ? _string(m['lang']) : null,
    pictures: [
      for (final p in _list(media?['photos']))
        if (_web(_map(p)?['url']) case final u?) (url: _sized(u), alt: _string(_map(p)?['altText']).trim()),
    ],
    videos: [
      for (final v in [..._list(media?['videos']), if (external != null) external]) _web(_map(v)?['thumbnail_url']),
    ],
    // One quoted by one quoted is left out.
    quoted: quoted ? null : _post(m['quote'], quoted: true),
    poll: [
      for (final c in _list(_map(m['poll'])?['choices']))
        if (_map(c) case final choice?)
          '${_string(choice['label'])}: ${choice['percentage'] is num ? (choice['percentage']! as num).round() : 0}%',
    ],
    card: cardUrl == null ? null : (url: cardUrl, title: _string(card?['title']).trim()),
    long: _long(m['article']),
    replyTo: switch (_string(_map(m['replying_to'])?['status'])) { '' => null, final s => s },
    avatar: avatar?.replace(path: avatar.path.replaceFirst('_normal.', '_400x400.').replaceFirst('_200x200.', '_400x400.')),
  );
}

/// The thread in [body], what [xThreadAddress] answered about post [id].
/// Null when the post is not in it: gone, or its writer's alone to see.
XThread? readXThread(String body, String id) {
  final Object? raw;
  try {
    raw = jsonDecode(body);
  } on FormatException {
    return null;
  }
  final asked = _post(_map(raw)?['status']);
  if (asked == null) return null;
  final given = _list(_map(raw)?['thread']);
  final all = [for (final o in given) _post(o)];
  final at = all.indexWhere((p) => p?.id == asked.id);
  if (at < 0) return XThread(posts: [asked]);
  bool own(XPost? p) => p != null && p.handle == asked.handle;
  // A post gone from the middle leaves a hole, not an end.
  var from = at;
  while (from > 0 && (own(all[from - 1]) || (all[from - 1] == null && all.take(from - 1).any(own)))) {
    from--;
  }
  var to = at;
  while (to + 1 < all.length && (own(all[to + 1]) || (all[to + 1] == null && all.skip(to + 2).any(own)))) {
    to++;
  }
  final posts = [for (final p in all.sublist(from, to + 1)) if (p != null) p];
  var broken = posts.length < to + 1 - from || (from > 0 && all[from - 1] == null);
  for (var i = 1; i < posts.length; i++) {
    // Each answers one that is here.
    if (posts[i].replyTo case final r? when !posts.take(i).any((p) => p.id == r)) broken = true;
  }
  final before = [for (final p in all.take(from)) if (p != null) p];
  if (posts.first.replyTo != null && before.isEmpty) broken = true;
  return XThread(posts: posts, before: before, broken: broken);
}

/// Post [id] from [body], what [xPostAddress] answered: its words and who
/// wrote it.
XThread? readXPost(String body, String id) {
  final Object? raw;
  try {
    raw = jsonDecode(body);
  } on FormatException {
    return null;
  }
  final m = _map(raw);
  final html = _string(m?['html']);
  final words = RegExp(r'<p[^>]*>(.*?)</p>', dotAll: true).firstMatch(html)?[1];
  if (words == null) return null;
  // Its pictures, and links X has shortened, are links whose words say
  // nothing.
  final text = plainOfHtml(words
          .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'<a [^>]*>\s*(pic\.twitter\.com|pic\.x\.com)[^<]*</a>'), ''))
      .trim();
  if (text.isEmpty) return null;
  final by = _web(m?['author_url'])?.pathSegments.firstOrNull ?? '';
  final day = RegExp(r'>([A-Z][a-z]+) (\d{1,2}), (\d{4})</a>').firstMatch(html);
  final month = day == null ? -1 : _months.indexOf(day[1]!);
  return XThread(broken: true, posts: [
    XPost(
      id: id,
      name: _string(m?['author_name']).trim().isEmpty ? '@$by' : _string(m?['author_name']).trim(),
      handle: by,
      text: text,
      at: month < 0 ? null : DateTime.utc(int.parse(day![3]!), month + 1, int.parse(day[2]!)),
    ),
  ]);
}

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

final _link = RegExp(r'https?://[^\s<>"“”«»]+', caseSensitive: false);

/// The page a lone post is there to point to: a few words and one link. Null
/// for a thread, and for a post with something of its own to show.
({Uri url, String? title})? xPageOf(XThread thread) {
  if (thread.posts.length != 1 || thread.before.isNotEmpty) return null;
  final p = thread.first;
  if (p.long != null || p.pictures.isNotEmpty || p.videos.isNotEmpty || p.quoted != null || p.poll.isNotEmpty) return null;
  final links = {
    for (final m in _link.allMatches(p.text)) if (_web(_ofSentence(m[0]!)) case final u?) u,
    if (p.card?.url case final u?) u,
  }.where((u) => !_hosts.contains(u.host.replaceFirst('www.', '')) && u.host != 't.co').toList();
  if (links.length != 1) return null;
  if (countWords(p.text.replaceAll(_link, ' ')) > 60) return null;
  return (url: links.single, title: p.card?.title);
}

/// [link] without the full stop or the bracket its sentence closes with.
String _ofSentence(String link) {
  var to = link;
  while (RegExp(r'[.,;:!?…’\])}]$').hasMatch(to) &&
      !(to.endsWith(')') && ')'.allMatches(to).length <= '('.allMatches(to).length)) {
    to = to.substring(0, to.length - 1);
  }
  return to;
}

/// The number a post gives itself in its thread: "3/12 ", "(3/12)", "3/",
/// "3)", "3. ".
final _countFirst = RegExp(r'^\s*[(\[]?(\d{1,3})(?:\s?/\s?(?:\d{1,3}|[nNxX])?[)\]]?[.:)]?|[.)\]])(?=\s|$)\s*');
final _countLast = RegExp(r'\s*[(\[]?\b(\d{1,3})\s?/\s?(\d{1,3}|[nNxX])?[)\]]?\s*$');

/// The words of [posts] to read: without the count each gives itself, which
/// is only taken for one where most have it in turn; the names at the start
/// of an answer; the threads' own signs; and lines of nothing but tags.
List<String> xWordsOf(List<XPost> posts) {
  final said = [
    for (final p in posts)
      (p.replyTo == null ? p.text : p.text.replaceFirst(RegExp(r'^\s*(@\w{1,15}\s+)+'), '')).trim(),
  ];
  for (final count in [_countFirst, _countLast]) {
    var turn = 0;
    for (var i = 0; i < said.length; i++) {
      final n = int.tryParse(count.firstMatch(said[i])?[1] ?? '');
      if (n != null && (n - i - 1).abs() <= 1) turn++;
    }
    if (turn < 2 || turn * 2 < said.length) continue;
    for (var i = 0; i < said.length; i++) {
      final m = count.firstMatch(said[i]);
      final n = int.tryParse(m?[1] ?? '');
      if (n != null && (n - i - 1).abs() <= 2) said[i] = said[i].replaceRange(m!.start, m.end, '').trim();
    }
  }
  // And of nothing but dashes, drawn between one part and the next.
  final tags = RegExp(r'^((\s*#[\p{L}\p{N}_]+)+|[\s—–_*=•·-]+)\s*$', unicode: true);
  return [
    for (final s in said)
      [
        for (final line in s.replaceAll(RegExp('[🧵👇⬇️]+', unicode: true), ' ').split('\n'))
          if (!tags.hasMatch(line)) line.replaceAll(RegExp(r'[ \t]+'), ' ').trim(),
      ].join('\n').trim(),
  ];
}

String _nameOfSite(Uri u) => u.host.startsWith('www.') ? u.host.substring(4) : u.host;

/// [text] as paragraphs, a line to each, its links by the name of the page
/// or the site they lead to: an address is nothing to listen to.
String _paragraphs(String text, {({Uri url, String title})? card, String? lead}) {
  final out = StringBuffer();
  var linked = card == null;
  String anchor(Uri u, String words) => '<a href="${_attr('$u')}">${escapeHtml(words)}</a>';
  String line(String s) {
    final b = StringBuffer();
    var at = 0;
    for (final m in _link.allMatches(s)) {
      final to = _ofSentence(m[0]!);
      final u = _web(to);
      if (u == null) continue;
      final carded = card != null && u.toString() == card.url.toString();
      if (carded) linked = true;
      b
        ..write(escapeHtml(s.substring(at, m.start)))
        ..write(anchor(u, carded && card.title.isNotEmpty && s.trim() == to ? card.title : _nameOfSite(u)));
      at = m.start + to.length;
    }
    b.write(escapeHtml(s.substring(at)));
    return b.toString();
  }

  var first = true;
  for (final s in text.split('\n')) {
    if (s.trim().isEmpty) continue;
    out.write('<p>${first && lead != null ? lead : ''}${line(s.trim())}</p>\n');
    first = false;
  }
  if (first && lead != null) out.write('<p>${lead.trimRight()}</p>\n');
  if (!linked) out.write('<p>${anchor(card!.url, card.title.isEmpty ? _nameOfSite(card.url) : card.title)}</p>\n');
  return out.toString();
}

String _attr(String s) => escapeHtml(s).replaceAll('"', '&quot;');

/// Where the words read out of the picture kept as [key] go, once it has
/// been fetched (see packPage).
String wordsPlace(String key) => '<!--words $key-->';

/// Emoji and their like, which a title does without.
final _signs = RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}]+', unicode: true);

final _stop = RegExp(
  r'(?<![.\s(]\p{L})(?<!\b(?:Mr|Mrs|Ms|Dr|Prof|St|Sen|Rep|Gov|Gen|Jr|Sr|vs|No))[.?!;…](?=\s+[\p{Lu}\p{N}“"«‘(])',
  unicode: true,
);

/// What the article is called when it has no title of its own: its first
/// line, or the start of a long one.
String xTitleOf(XThread t, List<String> words) {
  if (t.first.long case final long? when long.title.isNotEmpty) return long.title;
  for (final said in words) {
    for (final line in said.replaceAll(_link, ' ').split('\n')) {
      final s = line.replaceAll('#', '').replaceAll(_signs, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (countWords(s) < 2) continue;
      if (s.length <= 80) return s.replaceFirst(RegExp(r'([:,;]|(?<=[\p{L}\p{N}]{2}[”"’)]?)\.)$', unicode: true), '');
      // Its first sentence, when that is short enough to be one; a name's
      // initial and "Dr." end none.
      final stop = _stop.allMatches(s).where((m) => m.end >= 20).firstOrNull;
      if (stop != null && stop.end <= 80) return s.substring(0, s[stop.start] == '.' ? stop.start : stop.end);
      final cut = s.substring(0, 60);
      final space = cut.lastIndexOf(' ');
      return '${(space > 30 ? cut.substring(0, space) : cut).trimRight().replaceFirst(RegExp(r'[,;:–—-]+$'), '')}…';
    }
  }
  return '${t.posts.length > 1 ? 'A thread' : 'A post'} by ${t.first.name}';
}

/// [t] as an article. Its page is headed by who wrote it, not by its title,
/// which is its own first words and would be heard twice.
Article xArticle(XThread t) {
  final images = <String, Uri>{};
  final out = StringBuffer();
  String picture(Uri u, String alt, {String? to}) {
    final key = 'images/article-${images.length}';
    images[key] = u;
    return '<img src="$key" alt="${_attr(alt)}"${to == null ? '' : ' data-href="${_attr(to)}"'}/>';
  }

  void shown(XPost p) {
    for (final pic in p.pictures) {
      final img = picture(pic.url, pic.alt);
      out.write('<figure>$img</figure>\n${wordsPlace('images/article-${images.length - 1}')}\n');
    }
    for (final still in p.videos) {
      out.write('<figure>${still == null ? '' : picture(still, '', to: '${p.url}')}'
          '<figcaption><a href="${_attr('${p.url}')}">Video on X</a></figcaption></figure>\n');
    }
  }

  void quote(XPost p) {
    final name = '<a href="${_attr('${p.url}')}">${escapeHtml(p.name)}</a>: ';
    out.write('<blockquote>\n');
    if (p.long case final long?) {
      out.write('<p>$name${escapeHtml(long.title)}</p>\n');
    } else {
      out.write(_paragraphs(xWordsOf([p]).single, card: p.card, lead: name));
    }
    out.write('</blockquote>\n');
    shown(p);
  }

  final words = xWordsOf(t.posts);
  t.before.forEach(quote);
  for (final (i, p) in t.posts.indexed) {
    if (i > 0) out.write('<hr/>\n');
    if (p.long case final long?) {
      for (final n in long.nodes) {
        out.write(n.picture == null ? n.html : '<figure>${picture(n.picture!, '')}</figure>\n');
      }
    } else {
      out.write(_paragraphs(words[i], card: p.card));
    }
    if (p.poll.isNotEmpty) out.write('<ul>${[for (final c in p.poll) '<li>${escapeHtml(c)}</li>'].join()}</ul>\n');
    shown(p);
    if (p.quoted case final q?) quote(q);
  }
  final title = xTitleOf(t, words);
  final long = t.first.long != null;
  final at = t.first.at;
  return madeArticle(
    title: title,
    heading: long ? title : '${t.first.name} on X',
    byline: t.first.name,
    signed: long,
    site: 'X',
    published: at == null ? null : (year: at.year, month: at.month, day: at.day),
    url: t.first.url,
    body: out.toString(),
    images: images,
    icons: [if (t.first.avatar case final a?) a],
    language: t.first.language,
    about: _about(t),
  );
}

/// What the save box says of [t]: how much of it there is.
String? _about(XThread t) {
  final n = t.posts.length;
  final pictures = t.pictures;
  final some = [
    if (n > 1) 'A thread of $n posts',
    if (pictures > 0) n > 1 ? (pictures == 1 ? 'with a picture' : 'with $pictures pictures')
        : (pictures == 1 ? 'A post with a picture' : 'A post with $pictures pictures'),
  ].join(', ');
  final said = [if (some.isNotEmpty) '$some.', if (t.broken) 'Part of it could not be had.'].join(' ');
  return said.isEmpty ? null : said;
}

// ------------------------------------------------- articles written on X

XLong? _long(Object? o) {
  final m = _map(o);
  final content = _map(m?['content']);
  if (m == null || content == null) return null;
  final entities = <String, Map<Object?, Object?>>{};
  switch (content['entityMap']) {
    case final List<Object?> l:
      for (final (i, e) in l.indexed) {
        final x = _map(e);
        if (x != null) entities['${x['key'] ?? i}'] = _map(x['value']) ?? x;
      }
    case final Map<Object?, Object?> l:
      l.forEach((k, e) {
        if (_map(e) case final x?) entities['$k'] = x;
      });
    default:
  }
  Uri? pictureOf(Object? media) {
    final info = _map(_map(media)?['media_info']);
    return _web(info?['original_img_url']) ?? _web(info?['media_url_https']);
  }

  final media = <String, Uri>{};
  for (final e in _list(m['media_entities'])) {
    final u = pictureOf(e);
    if (u == null) continue;
    for (final k in const ['media_id', 'id', 'media_key']) {
      final id = '${_map(e)?[k] ?? ''}';
      if (id.isNotEmpty) media[id] = u;
    }
  }
  final nodes = <({String? html, Uri? picture})>[];
  if (pictureOf(m['cover_media']) case final cover?) nodes.add((html: null, picture: cover));
  String? list;
  final items = StringBuffer();
  void closeList() {
    if (list == null) return;
    nodes.add((html: '<$list>$items</$list>\n', picture: null));
    items.clear();
    list = null;
  }

  for (final b in _list(content['blocks'])) {
    final block = _map(b);
    if (block == null) continue;
    final type = _string(block['type']);
    if (type == 'atomic') {
      closeList();
      for (final r in _list(block['entityRanges'])) {
        final e = entities['${_map(r)?['key']}'];
        final data = _map(e?['data']);
        for (final item in _list(data?['mediaItems'])) {
          if (media['${_map(item)?['mediaId'] ?? ''}'] case final u?) nodes.add((html: null, picture: u));
        }
        final tweet = _string(data?['tweetId']);
        if (tweet.isNotEmpty) {
          nodes.add((html: '<p><a href="https://x.com/i/status/${_attr(tweet)}">A post on X</a></p>\n', picture: null));
        }
      }
      continue;
    }
    final words = _styled(_string(block['text']), _list(block['entityRanges']), _list(block['inlineStyleRanges']), entities);
    if (words.trim().isEmpty) continue;
    final into = switch (type) {
      'unordered-list-item' => 'ul',
      'ordered-list-item' => 'ol',
      _ => null,
    };
    if (into != list) closeList();
    if (into != null) {
      list = into;
      items.write('<li>$words</li>');
      continue;
    }
    final tag = switch (type) {
      'header-one' || 'header-two' => 'h2',
      'header-three' || 'header-four' || 'header-five' || 'header-six' => 'h3',
      'blockquote' => 'blockquote',
      'code-block' => 'pre',
      _ => 'p',
    };
    nodes.add((html: '<$tag>$words</$tag>\n', picture: null));
  }
  closeList();
  final title = _string(m['title']).trim();
  return nodes.any((n) => n.html != null) ? XLong(title: title, nodes: nodes) : null;
}

/// [text] with the links and the bold and slanted words laid over it.
String _styled(String text, List<Object?> links, List<Object?> styles, Map<String, Map<Object?, Object?>> entities) {
  (int, int) span(Map<Object?, Object?> r) {
    final from = r['offset'] is num ? (r['offset']! as num).toInt() : 0;
    final length = r['length'] is num ? (r['length']! as num).toInt() : 0;
    return (from.clamp(0, text.length), (from + length).clamp(0, text.length));
  }

  final marks = <({int from, int to, String open, String close})>[];
  for (final o in links) {
    final r = _map(o);
    if (r == null) continue;
    final u = _web(_map(entities['${r['key']}']?['data'])?['url']);
    final (from, to) = span(r);
    if (u != null && to > from) marks.add((from: from, to: to, open: '<a href="${_attr('$u')}">', close: '</a>'));
  }
  for (final o in styles) {
    final r = _map(o);
    if (r == null) continue;
    final tag = switch (_string(r['style']).toLowerCase()) { 'bold' => 'b', 'italic' => 'i', _ => null };
    final (from, to) = span(r);
    if (tag != null && to > from) marks.add((from: from, to: to, open: '<$tag>', close: '</$tag>'));
  }
  if (marks.isEmpty) return escapeHtml(text);
  // Cut wherever one begins or ends, each piece in all that cover it: so
  // that none is closed inside another.
  final cuts = {0, text.length, for (final m in marks) ...[m.from, m.to]}.toList()..sort();
  final out = StringBuffer();
  for (var i = 0; i + 1 < cuts.length; i++) {
    final over = [for (final m in marks) if (m.from <= cuts[i] && m.to >= cuts[i + 1]) m];
    for (final m in over) {
      out.write(m.open);
    }
    out.write(escapeHtml(text.substring(cuts[i], math.max(cuts[i], cuts[i + 1]))));
    for (final m in over.reversed) {
      out.write(m.close);
    }
  }
  return out.toString();
}
