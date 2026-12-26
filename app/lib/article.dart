import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:tomevoice_document/tomevoice_document.dart' show LegacyEncodingException, countWords, decodeBytes, isDateline, isPassage, openingDates, repeatedOpening;

import 'html_tree.dart';
import 'sources/net.dart' show Net, friendlyError;
import 'video.dart' show SavedVideo, VideoPage;

/// A web page's article, made into a book of its own: an HTML document the
/// documents package reads like any HTML book, so notes, captions and the
/// way links and citations are spoken all work as they do in a book.
class Article {
  const Article({
    required this.title,
    required this.site,
    required this.url,
    required this.html,
    required this.text,
    this.byline,
    this.published,
    this.language,
    this.expectedWords,
    this.images = const {},
    this.spare = const [],
    this.icons = const [],
    this.webView = false,
    this.paywall = false,
    this.whole = false,
    this.scholarly = false,
    this.about,
    this.video,
  });

  final String title;

  /// Who wrote it ("Jane Doe"), when the page says.
  final String? byline;
  final String? language;
  final int? expectedWords;
  final Map<String, Uri> images;

  /// Other pictures the page offers for the article, tried in turn when the
  /// one over the text cannot be had.
  final List<Uri> spare;

  /// The site's own icons, the best to show large first: what stands on the
  /// cover of an article with no picture.
  final List<Uri> icons;
  final bool webView;
  final bool paywall;

  /// All there is of it, however short: a post, not a page read for its
  /// article.
  final bool whole;

  /// The page says it is a journal's article, a chapter or a thesis.
  final bool scholarly;

  /// What there is to it, when that is more than its words.
  final String? about;

  /// The video it is, for one that is there to be watched.
  final SavedVideo? video;

  bool get suspicious => paywall || (!whole && words < 150) ||
      (expectedWords != null && words * 2 < expectedWords!);

  /// The site's own name ("The Guardian"), or its address ("example.com").
  final String site;

  /// The day it came out, as the page wrote it (2026-03-03).
  final ({int year, int month, int day})? published;

  /// The page it was read from, after any redirects.
  final Uri url;

  /// The whole document: the title as its heading, the byline, where and
  /// when (shown, not read), then the article's headings, paragraphs,
  /// lists, quotes and captioned figures.
  final String html;

  /// This one, with [more] said of it.
  Article saying(String more) => Article(
        title: title, site: site, url: url, html: html, text: text, byline: byline, published: published,
        language: language, expectedWords: expectedWords, images: images, spare: spare, icons: icons,
        webView: webView, paywall: paywall, whole: whole, scholarly: scholarly, video: video,
        about: [if (about != null) about!, more].join('\n'),
      );

  /// The article's words, a paragraph a line.
  final String text;

  int get words => countWords(text);

  /// "From The Guardian · 3 March 2026", and the address below it: what the
  /// book's page shows of where the article came from.
  String get description => '$dateline\n$url';

  /// "From The Guardian · 3 March 2026".
  String get dateline => _dateline(site, published);
}

/// Why a link could not be read, in words for the reader. With [browse],
/// the page is worth opening in the browser instead.
class ArticleProblem implements Exception {
  const ArticleProblem(this.message, {this.browse = false, this.shut});

  final String message;
  final bool browse;

  /// The site that let nothing but a browser in, whichever its page.
  final String? shut;

  @override
  String toString() => message;
}

const browserCheckMessage = 'This site wants a browser check; open it in your browser instead.';
const _empty = ArticleProblem('There is no article on that page to read.');
const _signIn = ArticleProblem(
  'That page asks you to sign in first, so there is nothing on it to read. Open it in your browser instead.',
  browse: true,
);

/// "3 March 2026".
String dateLabel(({int year, int month, int day}) d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// Fewer words than this is not an article (a menu, a page drawn by script).
const _minWords = 30;

// ------------------------------------------------------------ videos in it

/// What the page shows from another site: a video, most often.
typedef _Embed = ({String kind, String? site, Uri to, Uri? picture, String? title});

/// On an embed's figure: where it leads (see [_xhtml]).
const _embedHref = 'data-tv-href';

/// The address a frame shows, wherever a page that waits for consent, or for
/// the reader to come near, has put it.
const _frameSources = [
  'src', 'data-src', 'data-lazy-src', 'data-src-cmplz', 'data-cmplz-src', 'data-litespeed-src', 'data-iframe-src',
  'data-original', 'data',
];

/// The video, or the sound, at [u]; null for any other address.
_Embed? _embedAt(Uri u, {String? title}) {
  final host = u.host.toLowerCase().replaceFirst(RegExp(r'^(www|m|web|geo|mobile)\.'), '');
  final path = u.pathSegments.where((s) => s.isNotEmpty).toList();
  String? after(Set<String> names) {
    final i = path.lastIndexWhere(names.contains);
    return i >= 0 && i + 1 < path.length ? path[i + 1] : null;
  }

  _Embed video(String site, String to, [String? picture]) =>
      (kind: 'Video', site: site, to: Uri.parse(to), picture: picture == null ? null : Uri.parse(picture), title: title);
  _Embed sound(String site, String to) => (kind: 'Audio', site: site, to: Uri.parse(to), picture: null, title: title);
  switch (host) {
    case 'youtube.com' || 'youtube-nocookie.com' || 'youtu.be':
      final id = u.queryParameters['v'] ??
          (host == 'youtu.be' ? path.firstOrNull : after(const {'embed', 'v', 'shorts', 'live'})) ??
          '';
      if (RegExp(r'^[\w-]{11}$').hasMatch(id) && id != 'videoseries') {
        return video('YouTube', 'https://www.youtube.com/watch?v=$id', 'https://i.ytimg.com/vi/$id/hqdefault.jpg');
      }
      final list = u.queryParameters['list'];
      return list == null ? null : video('YouTube', 'https://www.youtube.com/playlist?list=${Uri.encodeQueryComponent(list)}');
    case 'player.vimeo.com' || 'vimeo.com':
      final id = host == 'vimeo.com' ? path.firstOrNull : after(const {'video'});
      return id == null || int.tryParse(id) == null ? null : video('Vimeo', 'https://vimeo.com/$id');
    case 'dailymotion.com':
      final id = u.queryParameters['video'] ?? after(const {'video'});
      return id == null || !RegExp(r'^\w+$').hasMatch(id)
          ? null
          : video('Dailymotion', 'https://www.dailymotion.com/video/$id', 'https://www.dailymotion.com/thumbnail/video/$id');
    case 'facebook.com':
      final to = Uri.tryParse(u.queryParameters['href'] ?? '');
      if (to == null || !to.isScheme('https') || !path.contains('plugins')) return null;
      return (kind: path.last.startsWith('video') ? 'Video' : 'Post', site: 'Facebook', to: to, picture: null, title: title);
    case 'instagram.com':
      final post = after(const {'reel', 'tv', 'p'});
      if (post == null) return null;
      final moving = !path.contains('p');
      return (
        kind: moving ? 'Video' : 'Post',
        site: 'Instagram',
        to: Uri.parse('https://www.instagram.com/${moving ? 'reel' : 'p'}/$post/'),
        picture: null,
        title: title,
      );
    case 'tiktok.com':
      final id = after(const {'video', 'v2', 'v3', 'v1', 'embed'});
      if (id == null || int.tryParse(id) == null) return null;
      final who = path.first.startsWith('@') ? path.first : '@';
      return video('TikTok', 'https://www.tiktok.com/$who/video/$id');
    case 'streamable.com' when path.isNotEmpty:
      return video('Streamable', 'https://streamable.com/${path.last}');
    case 'rumble.com' when path.contains('embed'):
      return video('Rumble', '$u');
    case 'player.twitch.tv':
      final id = u.queryParameters['video']?.replaceFirst('v', '');
      return id == null || int.tryParse(id) == null ? null : video('Twitch', 'https://www.twitch.tv/videos/$id');
    case 'embed.ted.com' when path.isNotEmpty:
      return video('TED', 'https://www.ted.com/${path.join('/')}');
    case 'archive.org' when path.contains('embed') && path.last != 'embed':
      return video('the Internet Archive', 'https://archive.org/details/${path.last}');
    case 'w.soundcloud.com':
      final to = Uri.tryParse(u.queryParameters['url'] ?? '');
      return to == null || !to.isScheme('https') ? null : sound('SoundCloud', '$to');
    case 'open.spotify.com' when path.contains('embed'):
      return sound('Spotify', 'https://open.spotify.com/${path.where((s) => s != 'embed').join('/')}');
    case 'embed.podcasts.apple.com':
      return sound('Apple Podcasts', 'https://podcasts.apple.com/${path.join('/')}');
  }
  return null;
}

/// Where the video at [u] plays, by its one address there; null for an
/// address known for no video.
Uri? embeddedAt(Uri u) => switch (_embedAt(u)) { (kind: 'Video', :final to, site: _, picture: _, title: _) => to, _ => null };

/// The video the page [html] is there to show, by what its head says of it;
/// null for a page that is there for something else.
VideoPage? videoPage(String html, {required Uri url, String? fallbackTitle}) {
  final doc = parseHtml(html);
  final said = <String, String>{};
  Map<String, Object?> video = const {};
  Uri? card;
  for (final e in doc.elements) {
    switch (e.tag) {
      case 'meta':
        final key = (e.attr('property') ?? e.attr('name') ?? '').trim().toLowerCase();
        final content = e.attr('content')?.trim() ?? '';
        if (key.isNotEmpty && content.isNotEmpty) said.putIfAbsent(key, () => content);
      case 'script' when (e.attr('type') ?? '').toLowerCase().contains('ld+json'):
        if (video.isEmpty) video = _linkedData(e.textContent).where((m) => _ldType(m) == 'videoobject').firstOrNull ?? const {};
      case 'link' when (e.attr('type') ?? '').toLowerCase() == 'application/json+oembed':
        final to = Uri.tryParse(e.attr('href')?.trim() ?? '');
        if (to != null) card ??= url.resolveUri(to);
    }
  }
  if (!(said['og:type'] ?? '').toLowerCase().startsWith('video')) return null;
  final meta = _Meta.read(doc, url, fallbackTitle);
  final seconds = _lasting(video['duration']) ??
      int.tryParse(said['og:video:duration'] ?? said['video:duration'] ?? '') ??
      0;
  final about = video['description'] is String ? video['description'] as String : said['og:description'] ?? said['description'] ?? '';
  // Some pages have all that is said in it, where search engines look for it.
  final whole = video['transcript'] is String ? plainOfHtml(video['transcript'] as String).trim() : '';
  final spoken = countWords(whole);
  return VideoPage(
    url: url,
    title: meta.title,
    site: meta.site,
    maker: _cleanByline(_ldAuthors(video['author'])) ?? meta.byline,
    seconds: seconds,
    published: _dayOf(video['uploadDate'] is String ? video['uploadDate'] as String : null) ?? meta.published,
    pictures: {
      for (final p in [...meta.pictures, if (_ldPicture(video['thumbnailUrl']) case final still?) still])
        if (Uri.tryParse(p) case final u?) url.resolveUri(u),
    }.where((u) => u.isScheme('https')).toList(),
    icons: articleIcons(doc, url),
    about: plainOfHtml(about),
    said: spoken >= 40 && spoken * 60 >= seconds * 40 ? whole : null,
    language: meta.language,
    card: seconds == 0 && (card?.isScheme('https') ?? false) ? card : null,
  );
}

/// How many seconds schema.org's "PT1H2M3S" is.
int? _lasting(Object? iso) {
  final m = iso is String ? RegExp(r'^P(?:(\d+)D)?T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)(?:\.\d+)?S)?$').firstMatch(iso.trim()) : null;
  if (m == null) return null;
  int n(int i) => int.parse(m[i] ?? '0');
  final all = ((n(1) * 24 + n(2)) * 60 + n(3)) * 60 + n(4);
  return all == 0 ? null : all;
}

/// What a player's frame is called by every page that has one.
final _playerTitle = RegExp(r'^\W*((you ?tube|vimeo|facebook|instagram|tik ?tok|dailymotion)\b.{0,25}|(embedded )?(video|content|media)( player)?|embed.{0,12}|player|iframe)\W*$',
    caseSensitive: false);

_Embed? _embedOf(HtmlNode e, Uri base) {
  String? title = _clean(e.attr('title') ?? e.attr('data-title') ?? '').replaceFirst(RegExp(r'\s+-\s+YouTube$'), '');
  if (title.isEmpty || title.length > 200 || _playerTitle.hasMatch(title)) title = null;
  Uri? at(String? s) {
    if (s == null || s.trim().isEmpty) return null;
    try {
      final u = base.resolve(s.trim());
      return const {'http', 'https'}.contains(u.scheme) && u.host.isNotEmpty ? u : null;
    } on FormatException {
      return null;
    }
  }

  switch (e.tag) {
    case 'iframe' || 'frame' || 'embed' || 'object' || 'amp-iframe':
      for (final key in _frameSources) {
        final u = at(e.attr(key));
        if (u != null && _embedAt(u, title: title) != null) return _embedAt(u, title: title);
      }
    case 'lite-youtube' || 'amp-youtube' || 'youtube-video':
      final id = e.attr('videoid') ?? e.attr('data-videoid') ?? e.attr('video-id') ?? '';
      return _embedAt(Uri(scheme: 'https', host: 'youtu.be', path: id), title: title);
    case 'lite-vimeo' || 'amp-vimeo':
      return _embedAt(Uri(scheme: 'https', host: 'vimeo.com', path: e.attr('videoid') ?? e.attr('data-videoid') ?? ''), title: title);
    case 'video':
      // A clip that plays by itself, over and over, is a moving picture.
      if (e.attrs.containsKey('autoplay') && (e.attrs.containsKey('loop') || e.attrs.containsKey('muted'))) return null;
      final to = at(e.attr('src')) ?? e.elements.where((s) => s.tag == 'source').map((s) => at(s.attr('src'))).nonNulls.firstOrNull;
      if (to == null) return null;
      return (kind: 'Video', site: null, to: to, picture: at(e.attr('poster')), title: title);
    case 'blockquote' || 'div' || 'section':
      final cls = e.attr('class') ?? '';
      if (cls.contains('instagram-media')) {
        final u = at(e.attr('data-instgrm-permalink')) ??
            e.elements.where((a) => a.tag == 'a').map((a) => at(a.attr('href'))).nonNulls.firstOrNull;
        return u == null ? null : _embedAt(u);
      }
      if (cls.contains('tiktok-embed')) return at(e.attr('cite')) == null ? null : _embedAt(at(e.attr('cite'))!);
      if (RegExp(r'(^|\s)fb-(video|post)(\s|$)').hasMatch(cls)) {
        final to = at(e.attr('data-href'));
        if (to == null) return null;
        return (kind: cls.contains('fb-video') ? 'Video' : 'Post', site: 'Facebook', to: to, picture: null, title: null);
      }
  }
  // An address by itself, which the site turns into its player.
  if (const {'p', 'div', 'figure'}.contains(e.tag) && !e.elements.any((d) => d.tag != 'a' && d.tag != 'br')) {
    final text = _clean(e.textContent);
    if (text.length < 200 && RegExp(r'^https?://\S+$').hasMatch(text)) {
      final u = at(text);
      final found = u == null ? null : _embedAt(u);
      if (found?.kind == 'Video') return found;
    }
  }
  return null;
}

/// Boxes that come up over the page, or run beside it: a video of the
/// site's own, not the article's.
const _overPage = {'popup', 'pop', 'modal', 'overlay', 'lightbox', 'offcanvas', 'sticky'};
const _besidePage = {'sidebar', 'footer', 'ad', 'ads', 'advert', 'advertisement', 'related', 'recommended', 'newsletter', 'promo', 'sponsored'};

/// The videos [doc] shows from elsewhere, which are frames and scripts that
/// a reader has no use for, each put as a figure that leads to it: its
/// picture, when it has one to be had, and a line that says what it is.
void _placeEmbeds(HtmlNode doc, Uri base, {required bool pictures}) {
  final met = <Uri>{};
  for (final e in doc.elements.toList()) {
    if (e.parent == null || !doc.contains(e)) continue;
    final found = _embedOf(e, base);
    if (found == null) continue;
    var over = false;
    for (HtmlNode? p = e; p != null && p.isElement && !over; p = p.parent) {
      over = p.tag == 'footer' || p.tag == 'nav' || _nameWords(p).any(_overPage.contains);
    }
    if (over || !met.add(found.to)) {
      if (!over) e.remove();
      continue;
    }
    // The boxes that hold nothing else go with it: some are named as what a
    // reader leaves out ("social-embed").
    var top = e;
    while (true) {
      final up = top.parent;
      if (up == null || !up.isElement || const {'article', 'main', 'body', 'td', 'th', 'html'}.contains(up.tag)) break;
      if (up.elements.any((d) => d.tag == 'figcaption' && _clean(d.textContent).isNotEmpty)) break;
      if (up.children.any((c) => !identical(c, top) && (c.isText ? c.text.trim().isNotEmpty : _clean(c.textContent).isNotEmpty || c.tag == 'img' || c.elements.any((d) => d.tag == 'img' || d.tag == 'iframe')))) break;
      if (_nameWords(up).any(_besidePage.contains)) {
        over = true;
        break;
      }
      top = up;
    }
    if (over) continue;
    final parent = top.parent;
    if (parent == null) continue;
    final says = [
      found.site == null ? found.kind : '${found.kind} on ${found.site}',
      if (found.title != null) found.title!,
    ].join(': ');
    final figure = HtmlNode.element('figure', {_embedHref: '${found.to}'});
    if (pictures && found.picture != null) figure.append(HtmlNode.element('img', {'src': '${found.picture}', 'alt': ''}));
    figure.append(HtmlNode.element('figcaption')..append(HtmlNode.text(says)));
    figure.parent = parent;
    parent.children[parent.children.indexOf(top)] = figure;
    top.parent = null;
  }
}

// ---------------------------------------------------------------- captions

/// The most a caption says, in characters: more is the text's own.
const _longestCaption = 600;

/// Whether [e]'s class says it is a picture's words, or holds a picture and
/// its words: "caption", WordPress's "wp-caption-text", "image-label",
/// "photoCredit", "lezanta".
bool _namedCaption(HtmlNode e) {
  if (!const {'p', 'div', 'span', 'small', 'em', 'dd', 'cite', 'section', 'h4', 'h5', 'h6'}.contains(e.tag)) return false;
  final words = _nameWords(e);
  bool any(Set<String> of) => words.any(of.contains);
  return words.any((w) => w.startsWith('caption') || w.endsWith('caption') || w.startsWith('lezant')) ||
      (any(const {'image', 'img', 'photo', 'picture', 'media', 'figure'}) &&
          any(const {'label', 'credit', 'credits', 'description', 'legend', 'copyright', 'source'})) ||
      any(const {'photocredit', 'imagecredit', 'photographer'});
}

/// What a page calls a picture's caption, beside the picture, made one in so
/// many words: a few of them in a box of their own look like a page's
/// furniture otherwise, and were left out.
void _markCaptions(HtmlNode doc) {
  for (final e in doc.elements.toList()) {
    if (!_namedCaption(e) || e.parent == null) continue;
    final says = _clean(e.textContent);
    if (says.isEmpty || says.length > _longestCaption) continue;
    if (e.elements.any((d) => const {'img', 'figcaption', 'h1', 'h2', 'h3', 'blockquote', 'ul', 'ol'}.contains(d.tag))) continue;
    final by = e.parent!;
    if (_inside(e, 'figcaption')) continue;
    bool holds(HtmlNode? n) => n != null && n.isElement && (n.tag == 'img' || n.elements.any((d) => d.tag == 'img'));
    // Right after the picture, or in the one box with it.
    final before = by.children.take(by.children.indexOf(e)).where((c) => !c.isText || c.text.trim().isNotEmpty).lastOrNull;
    if (!holds(before) && !(holds(by) && _clean(by.textContent).length <= says.length + 40)) continue;
    final caption = HtmlNode.element('figcaption');
    for (final c in e.children) {
      caption.append(c);
    }
    caption.parent = by;
    by.children[by.children.indexOf(e)] = caption;
    e.parent = null;
  }
}

bool _inside(HtmlNode e, String tag) {
  for (var p = e.parent; p != null; p = p.parent) {
    if (p.tag == tag) return true;
  }
  return false;
}

/// A line that credits a picture ("Photo: Jane Doe/Reuters", "© 1968").
final creditLine = RegExp(
  r'^[(\[]?\s*(©|(photo(graph)?s?|images?|pictures?|illustrations?|graphics?|artwork|cover (image|photo)|credits?|courtesy|'
  r'φωτο(γραφ[ίι]ας?|γρ\.?)?|εικόν?να|πηγή( φωτογραφίας| εικόνας)?)(\s+(by|credit|courtesy|από|via)\b|\s*[:©/]))',
  caseSensitive: false,
  unicode: true,
);

/// What a picture is called before its credit: "Lead image: …", "All images ©".
final _whichPicture = RegExp(r'^(lead|main|top|cover|header|banner|featured?|all|article)\s+(?=(photo|image|picture|illustration))', caseSensitive: false);

/// Lines that credit a picture, away from it (at the article's end, often),
/// made captions: shown, and not read out.
void _markCredits(HtmlNode root) {
  for (final e in root.elements.toList()) {
    if (!const {'p', 'div'}.contains(e.tag) || e.parent == null || e.elements.any((d) => _blockTags.contains(d.tag) || d.tag == 'img')) continue;
    final says = _clean(e.textContent).replaceFirst(_whichPicture, '');
    if (says.isEmpty || says.length > 160 || !creditLine.hasMatch(says) || _inside(e, 'figure')) continue;
    _wrap(e.parent!, [e], HtmlNode.element('figcaption'));
  }
}

/// [some] of [parent]'s children, one after the other, put in [box] where
/// the first of them stood.
void _wrap(HtmlNode parent, List<HtmlNode> some, HtmlNode box) {
  final at = parent.children.indexOf(some.first);
  for (final n in some.toList()) {
    n.remove();
    box.append(n);
  }
  box.parent = parent;
  parent.children.insert(at, box);
}

/// Who a post from a social network is by and when, under its words: "— NASA
/// (@NASA) December 23, 2026".
final _signature = RegExp(r'^[—–-]\s*.{1,80}\(@\w{1,30}\).{0,40}$');

/// The short address a post ends in, of itself or of its picture.
final _shortLink = RegExp(r'^(https?://t\.co/\S+|pic\.(twitter|x)\.com/\S+)$', caseSensitive: false);

/// Posts from a social network set in the article: who each is by is shown
/// as a caption is, and the short addresses go.
void _markPosts(HtmlNode root) {
  for (final a in root.elements.where((e) => e.tag == 'a').toList()) {
    if (_shortLink.hasMatch(a.textContent.trim())) a.remove();
  }
  for (final q in root.elements.where((e) => e.tag == 'blockquote').toList()) {
    final after = <HtmlNode>[];
    for (final c in q.children.reversed) {
      if (c.isElement && _blockTags.contains(c.tag)) break;
      after.insert(0, c);
    }
    if (after.isEmpty || after.length == q.children.length) continue;
    if (_signature.hasMatch(_clean([for (final n in after) n.textContent].join()))) _wrap(q, after, HtmlNode.element('figcaption'));
  }
}

/// A class or id that says a note is within the words it is a note to, and
/// one that says it is only its mark or what holds both.
final _noteName = RegExp(r'(foot|side|margin|end)[-_]?note', caseSensitive: false);
final _noteMark = RegExp(r'ref|link|anchor|wrap|trigger|number|marker|toggle|term|contain', caseSensitive: false);

/// A note's mark: "1", "[2]", "*".
final _mark = RegExp(r'^[\[(]?(\d{1,3}|[*†‡§]{1,3})[\])]?$');

/// A paper that LaTeXML made a page of, as arXiv does of nearly all of its
/// own, says by the class of each part what it is. Its title and its writers
/// are put where other pages have theirs, and what is only for the printed
/// page goes: where the writers work and their addresses, and commands of
/// LaTeX that were not understood. [titled]: it has a name already, for when
/// it does not say which of its words are its title (the page then goes by
/// its first section's).
void _tidyPaper(HtmlNode doc, {required bool titled}) {
  bool isA(HtmlNode e, String name) => (e.attr('class') ?? '').split(' ').contains(name);
  void breaksToSpaces(HtmlNode within) {
    for (final br in within.elements.where((e) => e.tag == 'br').toList()) {
      _replace(br, HtmlNode.text(' '), const []);
    }
  }

  for (final e in doc.elements.toList()) {
    if (isA(e, 'ltx_ERROR') || isA(e, 'ltx_note_type') || isA(e, 'ltx_role_footnotemark') || isA(e, 'ltx_dates')) {
      e.remove();
    } else if (isA(e, 'ltx_bib_author')) {
      // Not who wrote this.
      e.attrs.remove('class');
    } else if (isA(e, 'ltx_role_footnotetext') && countWords(e.textContent) < 8) {
      // Where a writer works, by the number at their name.
      e.remove();
    } else if (e.tag == 'math') {
      // A short formula is a word of its sentence.
      for (final a in e.elements.where((a) => a.tag.startsWith('annotation')).toList()) {
        a.remove();
      }
      final said = e.textContent.replaceAll(RegExp(r'[\s\u2061-\u2064]+'), '');
      if (said.isNotEmpty && said.length <= 40 && e.attr('display') != 'block') _replace(e, HtmlNode.text(said), const []);
    }
  }
  for (final n in doc.descendants.where((n) => n.isText && n.text.contains(r'\'))) {
    n.text = _withoutTex(n.text);
  }

  final title = doc.elements.where((e) => e.tag == 'title').firstOrNull;
  final heading = doc.elements.where((e) => isA(e, 'ltx_title_document')).firstOrNull;
  if (heading != null) {
    breaksToSpaces(heading);
    if (title != null) {
      _replace(title, HtmlNode.element('title'), [HtmlNode.text(_clean(heading.textContent))]);
    }
  } else if (titled) {
    title?.remove();
  }

  final names = <String>[];
  for (final person in doc.elements.where((e) => isA(e, 'ltx_personname'))) {
    // The name is the first line of what is said of them.
    final line = StringBuffer();
    for (final n in person.descendants) {
      if (n.tag == 'br' && line.toString().trim().isNotEmpty) break;
      if (n.isText && !_inside(n, 'sup')) line.write(n.text);
    }
    final name = _clean('$line').replaceAll(RegExp(r'^[\W\d_]+|[^\p{L}.)]+$', unicode: true), '');
    if (countWords(name) > 1 && name.length <= 60 && !name.contains('@')) names.add(name);
  }
  if (names.isNotEmpty) {
    final all = names.length == 1 ? names.single : '${names.take(names.length - 1).join(', ')} and ${names.last}';
    final by = all.length <= 90 ? all : '${names.first} and others';
    doc.children.insert(0, HtmlNode.element('meta', {'name': 'author', 'content': by})..parent = doc);
    for (final e in doc.elements.where((e) => isA(e, 'ltx_authors')).toList()) {
      e.remove();
    }
  }
}

final _texCommand = RegExp(r'\\(?:lx@[\w@]+|cite(?=\[))');

/// [text] without the commands of LaTeX's own that LaTeXML left in it: of
/// each, the words it was to show; of a reference to another work, nothing.
String _withoutTex(String text) {
  final m = _texCommand.firstMatch(text);
  if (m == null) return text;
  // What it is given, one after another: [..] and {..}, which nest.
  final given = <String>[];
  var at = m.end;
  while (at < text.length && (text[at] == '[' || text[at] == '{')) {
    final (open, shut) = text[at] == '[' ? ('[', ']') : ('{', '}');
    var depth = 0;
    var end = at;
    do {
      if (text[end] == open) depth++;
      if (text[end] == shut) depth--;
      end++;
    } while (depth > 0 && end < text.length);
    if (depth > 0) return text;
    given.add(text.substring(at + 1, end - 1));
    at = end;
  }
  final shown = m[0]!.startsWith(r'\cite') || given.isEmpty
      ? ''
      : given.last.replaceAll(RegExp(r'\\[a-zA-Z]+(\[[^\]]*\])?(\{[\d.,]*\})?|[{}]'), '');
  return '${text.substring(0, m.start)}$shown${_withoutTex(text.substring(at))}';
}

/// Notes some pages keep within the sentence they belong to, often hidden
/// until a tap, marked before what is hidden goes: [_notesAfter] puts them
/// after their paragraph.
void _findNotes(HtmlNode doc) {
  for (final e in doc.elements.toList().reversed) {
    if (!const {'span', 'small', 'div', 'aside', 'cite'}.contains(e.tag)) continue;
    final parent = e.parent;
    if (parent == null || !parent.isElement) continue;
    final name = '${e.attr('class') ?? ''} ${e.attr('id') ?? ''}';
    final tip = e.attr('role') == 'tooltip' || name.toLowerCase().contains('tooltip');
    if (!tip && !_noteName.hasMatch(name)) continue;
    if (countWords(_clean(e.textContent)) < 3 || e.elements.any((d) => d.attrs.containsKey(_noteAttr))) continue;
    // A word with its meaning in a bubble is no note: it has no mark.
    final before = parent.children.take(parent.children.indexOf(e)).where((c) => !c.isText || c.text.trim().isNotEmpty).lastOrNull;
    final marked = before != null && _mark.hasMatch(_clean(before.textContent));
    if (!marked && (tip || _noteMark.hasMatch(name))) continue;
    if (marked && before.isText && parent.children.length <= 3) {
      // The mark and its note in one: what is left of it is a mark.
      final sup = HtmlNode.element('sup')..parent = parent;
      parent.children[parent.children.indexOf(before)] = sup;
      before.parent = null;
      sup.append(before);
    }
    e.attrs.clear();
    e.attrs[_noteAttr] = marked ? _clean(before.textContent) : '';
  }
}

/// On a note [_findNotes] found: the mark it goes by, if any.
const _noteAttr = 'data-tv-note';

/// A tag some sites leave in a note as "(<)em(>)".
final _tagInWords = RegExp(r'\(<\)/?\w+.*?\(>\)');

/// The notes [_findNotes] marked, each put after its paragraph, where notes
/// are shown and do not break into a sentence that is read out.
void _notesAfter(HtmlNode root) {
  for (final e in root.elements.where((e) => e.attrs.containsKey(_noteAttr)).toList()) {
    // The paragraph it is in; else the loose words it is among.
    HtmlNode? block;
    HtmlNode? within;
    for (var p = e; p.parent != null && block == null; p = p.parent!) {
      final up = p.parent!;
      if (_textBlocks.contains(up.tag)) block = up;
      if (within == null && (identical(up, root) || _blockTags.contains(up.tag))) within = p;
      if (identical(up, root)) break;
    }
    final after = block != null && !identical(block, root) ? block : within;
    final parent = after?.parent;
    if (after == null || parent == null) continue;
    final beside = parent.children;
    var at = beside.indexOf(after) + (identical(after, e) ? 0 : 1);
    e.remove();
    final aside = HtmlNode.element('div', {'role': 'doc-footnote'});
    // Its mark comes with it: a paragraph may have several.
    final mark = e.attr(_noteAttr) ?? '';
    if (mark.isNotEmpty && !_clean(e.textContent).startsWith(mark)) {
      aside
        ..append(HtmlNode.element('sup')..append(HtmlNode.text(mark)))
        ..append(HtmlNode.text(' '));
    }
    for (final c in e.children) {
      aside.append(c);
    }
    for (final n in aside.descendants.where((n) => n.isText)) {
      n.text = n.text.replaceAll(_tagInWords, '');
    }
    aside.parent = parent;
    if (!identical(after, block)) {
      while (at < beside.length && !_blockTags.contains(beside[at].tag)) {
        at++;
      }
    }
    while (at < beside.length && beside[at].attr('role') == 'doc-footnote') {
      at++;
    }
    beside.insert(at, aside);
  }
}

/// Which of [blocks], an article's paragraphs in order, only say again what
/// another says within it: a sentence set in large letters beside the text
/// (a pull quote), which nobody wants to hear twice. Those the page calls
/// so ([pulled]), and those it sets as a quotation ([quoted]) that are not
/// led up to ("he wrote:") nor quoted by the longer paragraph in its turn.
/// A plain paragraph that comes back is the writer's own doing.
Set<int> saidAgain(List<String> blocks, {required Set<int> pulled, required Set<int> quoted}) {
  final keys = [for (final b in blocks) _norm(b)];
  final words = [for (final b in blocks) countWords(b)];
  final out = <int>{};
  for (final i in {...pulled, ...quoted}) {
    if (words[i] < 6 || words[i] > 80 || keys[i].length < 25) continue;
    if (!pulled.contains(i) && i > 0 && RegExp(r'[:,]\s*$').hasMatch(blocks[i - 1])) continue;
    for (var j = 0; j < blocks.length; j++) {
      if (j == i || words[j] < 25 || keys[j].length < keys[i].length * 1.3 || !keys[j].contains(keys[i])) continue;
      if (!pulled.contains(i)) {
        final first = [for (final w in _aWord.allMatches(blocks[i]).take(5)) RegExp.escape(w[0]!)].join(r'[^\p{L}\p{N}]+');
        final at = RegExp(first, caseSensitive: false, unicode: true).firstMatch(blocks[j])?.start ?? 0;
        if (RegExp(r'[“"«‘]\s*$').hasMatch(blocks[j].substring(0, at))) continue;
      }
      out.add(i);
      break;
    }
  }
  return out;
}

/// The pull quotes of [root] taken out (see [saidAgain]).
void _dropPullQuotes(HtmlNode root) {
  final blocks = [
    for (final e in root.elements)
      if (const {'p', 'div', 'blockquote', 'h2', 'h3', 'h4', 'h5', 'h6'}.contains(e.tag) &&
          !e.elements.any((d) => _blockTags.contains(d.tag)) &&
          !const {'li', 'ul', 'ol', 'dl', 'dd'}.any((t) => _inside(e, t)) &&
          e.textContent.trim().isNotEmpty)
        e,
  ];
  final pulled = <int>{};
  final quoted = <int>{};
  for (final (i, e) in blocks.indexed) {
    if (e.tag == 'blockquote' || _inside(e, 'blockquote')) quoted.add(i);
    HtmlNode? p = e;
    for (var up = 0; up < 4 && p != null && p.isElement && !identical(p, root); up++, p = p.parent) {
      final name = '${p.attr('class') ?? ''} ${p.attr('id') ?? ''}'.toLowerCase();
      if (name.contains('pull') && name.contains('quote')) pulled.add(i);
      // In a box that is called nothing.
      if (p.tag == _boxTag && !p.elements.any((d) => d.attrs.containsKey(_boxTitle))) pulled.add(i);
    }
  }
  if (pulled.isEmpty && quoted.isEmpty) return;
  for (final i in saidAgain([for (final e in blocks) _clean(e.textContent)], pulled: pulled, quoted: quoted)) {
    var top = blocks[i];
    while (true) {
      final up = top.parent;
      if (up == null || !up.isElement || identical(up, root) || _clean(up.textContent) != _clean(top.textContent) || up.elements.any((d) => d.tag == 'img')) break;
      top = up;
    }
    top.remove();
  }
}

/// What [_markBoxes] and [_markTables] make of the boxes and the tables they
/// find: tags no page has, so nothing else takes them for a block of its own.
/// A table's cells are kept in [_cells], out of the way of what is said.
const _boxTag = 'tv-box';
const _tableTag = 'tv-table';
const _boxTitle = 'data-tv-title';
final _cells = Expando<({List<List<String>> rows, int heads})>();

/// What those who make pages call a box in the text, and what they call one
/// only as often as anything else.
final _boxName = RegExp(
  r'(?<![a-z])(call-?outs?|admonition|(key-?)?take-?aways?|key-?(points?|facts?|findings?)|fact-?(box|file)|fast-?facts?|'
  r'(info|note|tip|highlight|summary|text|explainer|definition|side|key)-?box|did-?you-?know|short-definition|tl-?dr|'
  r'markdown-alert|what-?(you-?)?(need-?)?to-?know|whatyouneedtoknow|at-a-glance)(?![a-z])',
);
final _maybeBoxName = RegExp(
  r'(?<![a-z])(note|tip|warning|alert|important|highlights?|panel|definition|explainer|box|in-?brief|has-background)(?![a-z])',
);

/// And what they call the site's own.
final _siteBox = RegExp(
  r'(?<![a-z])(cta|call-to-action|authors?|bio|quote|pull-?quote|faqs?|accordion|tabs?|gallery|player|embed|donate|donation|'
  r'support|member|paywall|promo|toc|table-of-contents|contents|card)(?![a-z])',
);

/// What a box is called, on a page whose names say nothing.
final _boxTitles = RegExp(
  r'^(the )?(key (points?|takeaways?|facts?|findings?)|(main |quick )?takeaways?|at a glance|in brief|in a nutshell|(fast|quick) facts?|'
  r'did you know|tl;?dr|(what )?(you )?need to know|what (you should|to) know|good to know|(story )?highlights|'
  r'(τα )?(βασικά|κύρια) σημεία|με μια ματιά|εν συντομία|συνοπτικά|(ήξερες|ξέρατε|γνωρίζατε|το ξέρατε)( ότι)?|'
  r'en bref|à retenir|l.essentiel|les points clés|auf einen blick|das wichtigste( in kürze)?|kurz (und|&) knapp|'
  r'en resumen|(las )?claves|puntos clave|de un vistazo|in breve|punti chiave|em resumo|pontos-chave)\s*[:?;.…]*$',
  caseSensitive: false,
  unicode: true,
);
final _asks = RegExp(
  r'\b(sign up|subscrib\w+|newsletters?|donat\w+|support us|follow us|become a member|join (us|our)|advertis\w+)\b|εγγραφ|συνδρομ|στηρίξ|ακολουθήστε',
  caseSensitive: false,
);

/// Whether [e] is a box its writer set apart from the text around it ("Key
/// points", a definition, a note in passing), and what it is called, if
/// anything. A page is full of blocks with a border: most are the site's
/// own, so it takes what the page calls it or what is written over it.
({HtmlNode? title})? _boxOf(HtmlNode e) {
  if (!const {'div', 'section', 'aside'}.contains(e.tag)) return null;
  final name = '${e.attr('class') ?? ''} ${e.attr('id') ?? ''}'.toLowerCase();
  final named = _boxName.hasMatch(name) || e.attr('role') == 'note';
  if (_siteBox.hasMatch(name) || _nameWords(e).any(_isJunkWord)) return null;
  final raw = _clean(e.textContent);
  if (raw.length > 3000) return null;
  final words = countWords(raw);
  if (words < 6 || words > 400) return null;
  if (e.elements.any((d) => const {'form', 'input', 'article', 'h1', 'iframe', 'video', 'pre'}.contains(d.tag))) return null;
  var linked = 0;
  for (final a in e.elements.where((d) => d.tag == 'a' && d.attrs.containsKey('href'))) {
    linked += countWords(a.textContent);
  }
  if (linked * 5 > words * 2 || (words < 90 && _asks.hasMatch(raw))) return null;

  // The first of its blocks that says anything.
  bool block(HtmlNode d) => _blockTags.contains(d.tag) && _clean(d.textContent).isNotEmpty;
  final first = e.elements.where((d) => block(d) && !d.elements.any(block)).firstOrNull;
  final says = first == null ? '' : _clean(first.textContent);
  final titled = first != null &&
      says.length < raw.length &&
      raw.startsWith(says) &&
      countWords(says) <= 10 &&
      !RegExp(r'[.,;]$').hasMatch(says) &&
      !const {'li', 'dt', 'dd', 'td', 'th', 'blockquote', 'figcaption'}.contains(first.tag);
  if (titled) {
    final known = _boxTitles.hasMatch(says);
    final set = _headingTags.contains(first.tag) ||
        RegExp(r'title|label|head|kicker').hasMatch((first.attr('class') ?? '').toLowerCase()) ||
        _inBold(first);
    if ((named || _maybeBoxName.hasMatch(name)) && (set || known)) return (title: first);
    // With nothing to go by but what it is called, it has to stand among
    // plain paragraphs: a part of an article can be called so too.
    if (known && (e.parent?.children.where((d) => d.tag == 'p' && _visible(d.textContent) > 80).length ?? 0) >= 2) {
      return (title: first);
    }
  }
  final opens = _maybeBoxName.hasMatch(name) && _noteWords.hasMatch(raw);
  return (named || opens) && words >= 8 ? (title: null) : null;
}

/// How a box that is a note says so in its first words.
final _noteWords = RegExp(
  r'^(note|nb|n\.b\.|tip|warning|caution|important|hint|remember|σημείωση|προσοχή|συμβουλή)\s*[:.!—–-]',
  caseSensitive: false,
);

/// Boxes that stand right over the text, beside the block it is in ("Definition"):
/// its first words, and left out with all else that is not in that block.
void _takeBoxesOver(HtmlNode root) {
  final beside = root.parent?.children;
  if (beside == null) return;
  for (var i = beside.indexOf(root) - 1; i >= 0; i--) {
    final box = beside[i];
    if (_clean(box.textContent).isEmpty) continue;
    if (!box.isElement || _boxOf(box) == null) return;
    beside.removeAt(i);
    box.parent = root;
    root.children.insert(0, box);
  }
}

/// The boxes of [root] ([_boxOf]) made one kind, their headings no headings
/// of the article's. None where they would hold much of it: that is how the
/// page is laid out.
void _markBoxes(HtmlNode root, bool Function(HtmlNode e) kept) {
  final found = <(HtmlNode, HtmlNode?)>[];
  for (final e in root.elements) {
    if (kept(e) || (found.isNotEmpty && found.last.$1.contains(e))) continue;
    if (_boxOf(e) case (:final title)) found.add((e, title));
  }
  final held = found.fold(0, (n, b) => n + countWords(b.$1.textContent));
  if (found.isEmpty || held * 5 > countWords(root.textContent) * 2) return;
  for (final (box, title) in found) {
    for (final h in box.elements.where((d) => identical(d, title) || _headingTags.contains(d.tag)).toList()) {
      final says = _clean(h.textContent).replaceFirst(RegExp(r'\s*:$'), '');
      if (says.isEmpty) continue;
      _replace(h, HtmlNode.element('p', {_boxTitle: ''}), [HtmlNode.text(says)]);
    }
    _replace(box, HtmlNode.element(_boxTag), box.children);
  }
}

/// Boxes with nothing left in them but what they are called.
void _dropEmptyBoxes(HtmlNode root) {
  for (final box in root.elements.where((e) => e.tag == _boxTag).toList()) {
    final titles = box.elements.where((e) => e.attrs.containsKey(_boxTitle)).fold(0, (n, e) => n + _norm(e.textContent).length);
    if (_norm(box.textContent).length <= titles && !box.elements.any((e) => e.tag == _tableTag || e.tag == 'img')) box.remove();
  }
}

/// The widest and the longest a table is shown.
const _mostColumns = 8, _mostRows = 40;

/// What a page calls a table that is none of the article's.
final _siteTable = RegExp(r'infobox|navbox|sidebar|metadata|mbox|\btoc|calendar|vcard|sister|highlight|diff|footnote|reference');

/// The tables of data in [root] kept as their cells, to be shown in rows and
/// columns. Not one laid out to hold text or pictures, one of links, one too
/// wide for a page, nor Wikipedia's box of facts.
void _markTables(HtmlNode root, bool Function(HtmlNode e) kept) {
  for (final t in root.elements.where((e) => e.tag == 'table').toList()) {
    if (!root.contains(t) || kept(t) || _siteTable.hasMatch('${t.attr('class') ?? ''} ${t.attr('id') ?? ''}'.toLowerCase())) continue;
    if (const {'presentation', 'none'}.contains(t.attr('role'))) continue;
    const others = {'table', 'img', 'pre', 'form', 'input', 'h1', 'h2', 'h3', 'blockquote'};
    if (t.elements.any((d) => others.contains(d.tag))) continue;
    final read = _rowsOf(t);
    if (read == null) continue;
    final linked = t.elements.where((d) => d.tag == 'a').fold(0, (n, a) => n + _visible(a.textContent));
    if (linked * 2 > _visible(t.textContent)) continue;
    final caption = t.elements.where((d) => d.tag == 'caption').firstOrNull;
    final table = HtmlNode.element(_tableTag);
    _cells[table] = read;
    _replace(t, table, const []);
    if (caption != null && _clean(caption.textContent).isNotEmpty) {
      caption.remove();
      final words = HtmlNode.element('figcaption')..parent = table.parent;
      for (final c in caption.children) {
        words.append(c);
      }
      table.parent!.children.insert(table.parent!.children.indexOf(table) + 1, words);
    }
  }
}

/// The rows of [table], each as long as the others, and how many of the
/// first name its columns; null when it is no table of data to show.
({List<List<String>> rows, int heads})? _rowsOf(HtmlNode table) {
  final rows = <List<String>>[];
  var heads = 0;
  // Cells that reach down into rows to come, by column.
  final down = <int, int>{};
  for (final tr in table.elements.where((d) => d.tag == 'tr')) {
    if (rows.length > _mostRows) return null;
    final row = <String>[];
    void reach() {
      while ((down[row.length] ?? 0) > 0) {
        down[row.length] = down[row.length]! - 1;
        row.add('');
      }
    }

    var bold = true;
    for (final c in tr.children.where((d) => d.tag == 'td' || d.tag == 'th')) {
      reach();
      for (final mark in c.elements.where((d) => d.tag == 'sup' && _mark.hasMatch(_clean(d.textContent))).toList()) {
        mark.remove();
      }
      final says = _plainText(c).replaceAll('\n', ' ');
      if (says.length > 160) return null;
      if (says.isNotEmpty && c.tag != 'th' && !_inBold(c)) bold = false;
      final tall = int.tryParse(c.attr('rowspan') ?? '') ?? 1;
      final wide = (int.tryParse(c.attr('colspan') ?? '') ?? 1).clamp(1, 60);
      for (var i = 0; i < wide; i++) {
        if (tall > 1) down[row.length] = math.min(tall, _mostRows) - 1;
        row.add(i == 0 ? says : '');
      }
    }
    reach();
    if (row.every((c) => c.isEmpty)) continue;
    if (heads == rows.length && (tr.parent?.tag == 'thead' || bold)) heads++;
    rows.add(row);
  }
  final wide = rows.fold(0, (n, r) => math.max(n, r.length));
  for (final r in rows) {
    r.addAll(List.filled(wide - r.length, ''));
  }
  final empty = [for (var c = 0; c < wide; c++) if (rows.every((r) => r[c].isEmpty)) c];
  for (final c in empty.reversed) {
    for (final r in rows) {
      r.removeAt(c);
    }
  }
  final columns = wide - empty.length;
  if (rows.length < 2 || rows.length > _mostRows || columns < 2 || columns > _mostColumns) return null;
  // Most of its cells say something, and briefly: else it is a layout.
  final said = [for (final r in rows) ...r.where((c) => c.isNotEmpty)];
  if (said.length * 2 < rows.length * columns || said.fold(0, (n, c) => n + c.length) > said.length * 60) return null;
  // Words over columns of numbers are what the columns are called.
  final digit = RegExp(r'\d');
  if (heads == 0 &&
      !rows.first.any((c) => c.isEmpty || digit.hasMatch(c)) &&
      [for (var c = 0; c < columns; c++) c].any((c) => rows.skip(1).every((r) => digit.hasMatch(r[c])))) {
    heads = 1;
  }
  return (rows: rows, heads: heads < rows.length ? math.min(heads, 3) : 0);
}

/// What the numbers of sources and notes are called, where a page sets them
/// in small type and says so only in its style sheet.
final _markName = RegExp(r'citation|(foot|end)-?note|note-?ref|fn-?ref|reference');

/// Numbers of sources and notes stuck to a sentence made marks above the
/// line, which are seen and not said: "higher risk.1 Basic".
void _raiseMarks(HtmlNode root) {
  for (final e in root.elements.where((e) => const {'span', 'a', 'cite', 'small', 'b'}.contains(e.tag)).toList()) {
    if (!root.contains(e) || !_markName.hasMatch('${e.attr('class') ?? ''} ${e.attr('id') ?? ''}'.toLowerCase())) continue;
    if (!_mark.hasMatch(_clean(e.textContent)) || _inside(e, 'sup') || e.elements.any((d) => d.tag == 'sup')) continue;
    final sup = HtmlNode.element('sup');
    if (e.tag == 'a') {
      final parent = e.parent!;
      parent.children[parent.children.indexOf(e)] = sup..parent = parent;
      sup.append(e);
    } else {
      _replace(e, sup, e.children);
    }
  }
}

/// Whether all [e] says is set small or slanted, as a picture's words are.
bool _allSlanted(HtmlNode e) {
  for (final t in e.descendants.where((n) => n.isText && n.text.trim().isNotEmpty)) {
    var set = false;
    for (var p = t.parent; p != null && !set; p = p.parent) {
      set = const {'em', 'i', 'small'}.contains(p.tag);
      if (identical(p, e)) break;
    }
    if (!set) return false;
  }
  return true;
}

/// The paragraphs of [root] that are a picture's words, with nothing in the
/// page's own markup to say so: right after the picture, or in one
/// paragraph with it, and a credit or set small.
Set<HtmlNode> _captionsAfter(HtmlNode root) {
  final found = <HtmlNode>{};
  HtmlNode? shown;
  for (final n in root.descendants) {
    if (n.tag == 'img') {
      shown = n;
      continue;
    }
    if (!n.isElement || !const {'p', 'div'}.contains(n.tag) || n.elements.any((d) => _blockTags.contains(d.tag))) {
      if (n.isText && n.text.trim().isNotEmpty) shown = null;
      continue;
    }
    final says = _clean(n.textContent);
    if (says.isEmpty) continue;
    final own = n.elements.any((d) => d.tag == 'img');
    if ((own || shown != null) &&
        ((says.length <= 300 && creditLine.hasMatch(says)) || (says.length <= (own ? 300 : 160) && _allSlanted(n)))) {
      found.add(n);
    }
  }
  return found;
}

Uri canonicalArticleUrl(HtmlNode doc, Uri original) {
  for (final node in doc.elements.where((e) => e.tag == 'link')) {
    if (!(node.attr('rel') ?? '').toLowerCase().split(RegExp(r'\s+')).contains('canonical')) continue;
    final href = node.attr('href')?.trim();
    if (href == null || href.isEmpty) continue;
    try {
      final url = original.resolve(href);
      if (const {'http', 'https'}.contains(url.scheme) && url.host.isNotEmpty && url.userInfo.isEmpty) return url;
    } on FormatException {
      continue;
    }
  }
  return original;
}

String? articleLanguage(String text, String? declared) {
  final letters = RegExp(r'\p{L}', unicode: true).allMatches(text).length;
  final greek = RegExp(r'[\u0370-\u03FF\u1F00-\u1FFF]').allMatches(text).length;
  if (greek >= 8 && greek / math.max(1, letters) >= 0.35) return 'el';
  final tag = declared?.trim().toLowerCase();
  return tag != null && RegExp(r'^[a-z]{2,3}(-[a-z0-9]{1,8})*$').hasMatch(tag) ? tag : null;
}

/// Choose the image closest to a 1000 px column, taking lazy-load
/// attributes and picture sources into account.
Uri? articleImageUrl(HtmlNode img, Uri base) {
  final w = int.tryParse(img.attr('width') ?? '');
  final h = int.tryParse(img.attr('height') ?? '');
  if ((w != null && w > 0 && w <= 2) || (h != null && h > 0 && h <= 2)) return null;
  Uri? resolve(String? src) {
    if (src == null || src.trim().isEmpty) return null;
    try {
      final uri = base.resolve(src.trim());
      return const {'http', 'https'}.contains(uri.scheme) && uri.host.isNotEmpty && uri.userInfo.isEmpty ? uri : null;
    } on FormatException {
      return null;
    }
  }
  final variants = <(Uri, int)>[];
  final nodes = [img, if (img.parent?.tag == 'picture') ...img.parent!.children.where((n) => n.tag == 'source')];
  for (final node in nodes) {
    for (final key in ['data-srcset', 'srcset']) {
      final set = node.attr(key);
      if (set == null || set.trim().startsWith('data:')) continue;
      // An address may hold commas of its own ("w_1280,c_limit"), so the
      // list is read by its descriptors, not cut at every comma.
      for (final m in _srcsetEntry.allMatches(set)) {
        final url = resolve(m[1]);
        if (url == null) continue;
        final descriptor = m[2]!;
        final width = descriptor.endsWith('w') ? int.tryParse(descriptor.substring(0, descriptor.length - 1)) : null;
        final density = descriptor.endsWith('x') ? double.tryParse(descriptor.substring(0, descriptor.length - 1)) : null;
        if (width != null && width > 2) variants.add((url, width));
        if (density != null && density > 0 && density.isFinite && density < 100) variants.add((url, (density * 500).round()));
      }
    }
  }
  if (variants.isNotEmpty) {
    variants.sort((a, b) => (a.$2 - 1000).abs().compareTo((b.$2 - 1000).abs()));
    return variants.first.$1;
  }
  for (final key in ['data-src', 'data-original', 'data-lazy-src', 'src']) {
    final url = resolve(img.attr(key));
    if (url != null) return url;
  }
  return null;
}

/// The pictures of [doc] whose address is put in by the page's own script,
/// and which it gives again, whole, for a browser without scripts: that one.
void _takeSpares(HtmlNode doc, Uri base) {
  for (final spare in doc.elements.where((e) => e.tag == 'noscript').toList()) {
    final words = spare.textContent;
    if (!words.contains('<img')) continue;
    final whole = parseHtml(words).elements.where((e) => e.tag == 'img').toList();
    final beside = [...?spare.parent?.elements.where((e) => e.tag == 'img')];
    if (whole.length != 1 || beside.length != 1 || articleImageUrl(beside.single, base) != null) continue;
    if (articleImageUrl(whole.single, base) != null) beside.single.attrs.addAll(whole.single.attrs);
  }
}

/// Take out [img], which cannot be had, and with it the figure that held
/// nothing else but its caption.
void _dropPicture(HtmlNode img) {
  var up = img.parent;
  while (up != null && up.tag != 'figure') {
    up = up.parent;
  }
  img.remove();
  const others = {'img', 'iframe', 'video', 'audio', 'table', 'pre', 'blockquote', 'ul', 'ol'};
  if (up == null || up.elements.any((d) => others.contains(d.tag)) || _clean(up.textContent).length > _longestCaption) return;
  up.remove();
}

final _srcsetEntry = RegExp(r'([^\s,]\S*)\s+(\d+(?:\.\d+)?[wx])(?=\s*(?:,|$))');

/// The site's icons, the best to show large first: the home screen's
/// (180 px and up), then the largest PNG one, then /favicon.ico.
List<Uri> articleIcons(HtmlNode doc, Uri base) {
  final found = <(Uri, int)>[];
  for (final e in doc.elements.where((e) => e.tag == 'link')) {
    final rel = (e.attr('rel') ?? '').toLowerCase().split(RegExp(r'\s+'));
    final touch = rel.any((r) => r.startsWith('apple-touch-icon'));
    if (!touch && !rel.contains('icon')) continue;
    final href = e.attr('href')?.trim() ?? '';
    // A drawing (SVG) cannot be shown as a picture here.
    if (href.isEmpty || href.startsWith('data:') || (e.attr('type') ?? '').contains('svg') ||
        href.toLowerCase().split('?').first.endsWith('.svg')) {
      continue;
    }
    try {
      final url = base.resolve(href);
      if (!const {'http', 'https'}.contains(url.scheme) || url.host.isEmpty) continue;
      final size = int.tryParse(RegExp(r'^(\d+)x').firstMatch(e.attr('sizes') ?? '')?[1] ?? '') ?? (touch ? 180 : 32);
      found.add((url, size));
    } on FormatException {
      continue;
    }
  }
  found.sort((a, b) => b.$2.compareTo(a.$2));
  return {for (final f in found) f.$1, base.resolve('/favicon.ico')}.take(4).toList();
}

/// A picture's file name with what only says its size left out, to tell the
/// same picture at two sizes ("rice-1024x683.jpg", "rice.jpg?w=1200").
String _pictureName(Uri url) {
  var name = url.path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? '';
  // Twice, as a picture service carries an address written this way already.
  for (var i = 0; i < 2; i++) {
    try {
      name = Uri.decodeFull(name.replaceAll(RegExp('%(?![0-9A-Fa-f]{2})'), ''));
    } on Object {
      // Not UTF-8 underneath ("caf%E9"): the name as it stands tells the
      // picture as well, and one bad address must not lose the article.
      break;
    }
  }
  name = name.toLowerCase();
  // A picture service carries the picture's whole address as its last part.
  name = name.split('/').last;
  return name.replaceFirst(RegExp(r'\.[a-z]{3,4}$'), '').replaceFirst(RegExp(r'[-_](\d+x\d+|\d+w|scaled)$'), '');
}

/// A sharing picture that is the site's, not the article's.
final _sitePicture =
    RegExp(r'(^|[^a-z])((logo|default|fallback|icon|avatar|blank)([^a-z]|$)|placeholder|favicon)', caseSensitive: false);

/// Whether the picture at [url] says it is a strip many times wider than it
/// is tall ("rule-1024x39.png"): a line drawn between two parts.
bool _isRule(Uri url) {
  final m = RegExp(r'-(\d{2,4})x(\d{1,4})\.[a-z]{3,4}$').firstMatch(url.path.toLowerCase());
  return m != null && int.parse(m[1]!) >= 12 * math.max(1, int.parse(m[2]!));
}

/// The pictures that can stand over the article, the best first: those the
/// page is shared with, then the first large one it shows ([inPage]). The
/// text has none before it gets going on many sites, which put it outside
/// the article, where it was lost. Empty when the text has the best of these
/// further on; [opens], when it opens with a picture of its own, for which
/// they only stand by.
({List<Uri> pictures, bool opens}) _leadPictures(HtmlNode root, _Meta meta, Uri url, List<Uri> inPage) {
  const none = (pictures: <Uri>[], opens: false);
  final found = <Uri>[];
  final names = <String>{};
  for (final given in [...meta.pictures, ...inPage.map((u) => '$u')]) {
    final Uri lead;
    try {
      lead = url.resolve(given);
    } on FormatException {
      continue;
    }
    if (!const {'http', 'https'}.contains(lead.scheme) || lead.host.isEmpty) continue;
    final name = _pictureName(lead);
    if (_sitePicture.hasMatch(name) || lead.path.toLowerCase().endsWith('.svg') || _isRule(lead)) continue;
    if (found.contains(lead)) continue;
    if (name.isEmpty || names.add(name)) {
      found.add(lead);
    } else if (inPage.contains(lead)) {
      // The same picture as the page shows it, in place of one shared at a
      // size too large to fetch.
      found.insert(found.indexWhere((u) => _pictureName(u) == name) + 1, lead);
    }
  }
  if (found.isEmpty) return none;
  final best = found.take(4).toList();
  final name = _pictureName(found.first);
  var before = 0;
  for (final n in root.descendants) {
    if (n.isText) {
      before += _visible(n.text);
    } else if (n.tag == 'img') {
      if (before < 600) return (pictures: best, opens: true);
      final src = Uri.tryParse(n.attr('src') ?? '');
      if (src != null && name.isNotEmpty && _pictureName(src) == name) return none;
    }
  }
  return (pictures: best, opens: false);
}

/// How wide [img] comes, at its largest, as far as the page says; 0 when it
/// does not.
int _widthOf(HtmlNode img) {
  var width = int.tryParse(img.attr('width') ?? '') ?? 0;
  final sets = [img, if (img.parent?.tag == 'picture') ...img.parent!.children.where((n) => n.tag == 'source')];
  for (final node in sets) {
    for (final key in ['data-srcset', 'srcset']) {
      for (final m in _srcsetEntry.allMatches(node.attr(key) ?? '')) {
        if (m[2]!.endsWith('w')) width = math.max(width, int.tryParse(m[2]!.substring(0, m[2]!.length - 1)) ?? 0);
      }
    }
  }
  return width;
}

/// The figures of [doc] that are buttons, to open them larger, taken out of
/// them: a button goes with all it holds. Only a figure's pictures, and not
/// its small ones: any other is what the button does ("play"), or a menu's.
void _outOfButtons(HtmlNode doc) {
  for (final button in doc.elements.where((e) => e.tag == 'button').toList()) {
    var figure = false;
    for (var p = button.parent; p != null && !figure; p = p.parent) {
      figure = p.tag == 'figure';
    }
    if (!figure) continue;
    for (final img in button.elements.where((e) => e.tag == 'img').toList()) {
      final width = _widthOf(img);
      if (width > 0 && width < 300) continue;
      final picture = img.parent?.tag == 'picture' ? img.parent! : img;
      final to = button.parent;
      if (to == null) continue;
      picture.remove();
      to.children.insert(to.children.indexOf(button), picture..parent = to);
    }
  }
}

/// The words of a class that call a picture its writer's.
const _faces = {'avatar', 'gravatar', 'headshot', 'mugshot'};

/// Whether [img] is no picture of the article's: its writer's face, beside
/// the byline or at the end, or one the site's own look is made of. The face
/// stood first on every page of some sites, and was taken for the article's.
bool _isPortrait(HtmlNode img) {
  if (img.tag != 'img') return false;
  final src = (img.attr('src') ?? img.attr('data-src') ?? '').toLowerCase();
  if (src.contains('/wp-content/themes/') || src.contains('gravatar.com/') || src.contains('favicon')) return true;
  if (Uri.tryParse(src) case final at? when _isRule(at)) return true;
  final width = _widthOf(img);
  // A large one is of the article, whatever it is called.
  if (width >= 400) return false;
  if (_nameWords(img).any(_faces.contains)) return true;
  for (var p = img.parent, up = 0; p != null && up < 3; p = p.parent, up++) {
    if (_nameWords(p).any(_faces.contains)) return true;
    if (p.tag == 'a') return _toWriter(p);
  }
  return false;
}

/// Whether link [a] leads to a writer's own page on the site.
bool _toWriter(HtmlNode a) {
  if ((a.attr('rel') ?? '').toLowerCase().split(' ').contains('author')) return true;
  final path = [
    for (final s in Uri.tryParse(a.attr('href')?.trim() ?? '')?.pathSegments ?? const <String>[])
      if (s.isNotEmpty) s.toLowerCase(),
  ];
  return path.length >= 2 && _writers.contains(path[path.length - 2]);
}

const _writers = {'author', 'authors', 'contributor', 'contributors', 'writers', 'byline'};

/// Whether [e] is a link to someone's account with only its name for words
/// ("@yanisvaroufakis"), on its own rather than in a sentence.
bool _isHandle(HtmlNode e) {
  if (e.tag != 'a' || const {'p', 'li', 'span', 'em', 'i', 'td'}.contains(e.parent?.tag)) return false;
  final to = Uri.tryParse(e.attr('href')?.trim() ?? '');
  if (to == null || !_accounts.contains(to.host.replaceFirst('www.', ''))) return false;
  final name = to.pathSegments.where((s) => s.isNotEmpty).toList();
  return name.length == 1 && _norm(name.single) == _norm(e.textContent);
}

const _accounts = {'twitter.com', 'x.com', 'instagram.com', 'threads.net', 'bsky.app', 'facebook.com'};

/// Whether [e] is the line that says when the article is from and how long it
/// takes, set as a heading or a paragraph: it is over the text already.
bool _isDateline(HtmlNode e) =>
    (_headingTags.contains(e.tag) || e.tag == 'p') && !e.elements.any((d) => d.tag == 'img') && isDateline(_clean(e.textContent));

/// Names for words that only a screen reader is to say ("Article body copy",
/// "list 1 of 4"): of no use to one who sees the page, nor read out here.
final _unseen = RegExp(
  r'(^|\s)(u-|is-|a11y-|util-)?(sr-only|screen-?reader(-(text|only))?|visually-?hidden|hidden-visually|invis|'
  r'element-invisible|assistive-text|off-?screen)(?=\s|$)',
  caseSensitive: false,
);

/// Whether [e] is called by one of those names, and does not say what stands
/// beside it for the eye only: a first letter drawn large, a formula.
bool _isUnseen(HtmlNode e) =>
    _unseen.hasMatch(e.attr('class') ?? '') &&
    _visible(e.textContent) < 200 &&
    !(e.parent?.children.any((c) => c.isElement && c.attr('aria-hidden')?.trim().toLowerCase() == 'true') ?? false);

/// What says of a picture only the name of its file, which tells whoever
/// hears the page read nothing: "view-of-the-harbour-564660109", "IMG_2041.jpg".
final _saysOnlyFile = RegExp(
    r'^\S+\.(?:jpe?g|png|gif|webp|avif|svg)$'
    r'|^[^\s\-_]+(?:[\-_][^\s\-_]+){3,}$'
    r'|^(?:img|dsc[nf]?|image|photo|screenshot)[\-_ ]?\d+$',
    caseSensitive: false,
    unicode: true);

/// Signs drawn as pictures in a line of text, as some sites draw emoji, made
/// the signs they say they are, or taken out: the first one stood over the
/// article as its picture.
void _signsToText(HtmlNode root) {
  for (final img in root.elements.where((e) => e.tag == 'img').toList()) {
    final width = int.tryParse(img.attr('width') ?? '') ?? 0, height = int.tryParse(img.attr('height') ?? '') ?? 0;
    final small = width > 0 && width <= 32 && height > 0 && height <= 32;
    final alt = (img.attr('alt') ?? '').trim();
    final sign = alt.isNotEmpty && alt.runes.length <= 8 && !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(alt);
    if (!small && !(sign && _nameWords(img).contains('emoji'))) continue;
    if (sign) {
      _replace(img, HtmlNode.element('span'), [HtmlNode.text(alt)]);
    } else {
      img.remove();
    }
  }
}

/// Take out the boxes in the text that lead away from it, told by how they
/// are made, not by what they are called, which is new on every site and in
/// every language:
/// - other stories ("More to Explore"): every heading in it, but for the one
///   over them all, is a link to another page of the site, and there is no
///   more than a line or two to each;
/// - the site's own ("Current Issue"): a heading, and under it nothing but
///   such links, be they words or a picture;
/// - an appeal: what it opens with is a link to a page that asks for money,
///   or it asks its reader to give to this very site.
///
/// Where they hold many of the page's words they are what it is for: a list
/// of stories, an issue's contents.
void _dropStoryBoxes(HtmlNode root, Uri url, String? site, bool Function(HtmlNode e) kept) {
  final total = countWords(root.textContent);
  // "Make a donation to The Pier", in a box where "we" speak to "you".
  final forSite = site == null || site.length < 3
      ? null
      : RegExp(
          r'(?<!\p{L})(support|donat|gift|contribut|στηρί|στήρι|ενισχύ|ενίσχυ|δωρεά)\p{L}*[^\p{L}.!?]+(\p{L}+[^\p{L}.!?]+){0,4}'
          '${RegExp.escape(site.toLowerCase())}',
          unicode: true,
        );
  bool sameSite(Uri to) => to.host.replaceFirst('www.', '') == url.host.replaceFirst('www.', '');
  Uri? leadsTo(HtmlNode a) {
    final to = Uri.tryParse(a.attr('href')?.trim().replaceAll(RegExp(r'^\\?"|\\?"$'), '') ?? '');
    final at = to == null || to.hasEmptyPath && !to.hasAuthority ? null : url.resolveUri(to);
    return at == null || !at.isScheme('http') && !at.isScheme('https') ? null : at;
  }

  bool elsewhere(HtmlNode a) => switch (leadsTo(a)) {
        final to? => sameSite(to) && to.path != url.path && !_pictureFile.hasMatch(to.path),
        null => false,
      };
  // The link that all of heading [h] is, within [box].
  HtmlNode? linkOf(HtmlNode h, HtmlNode box) {
    for (HtmlNode? p = h; p != null && !identical(p, box.parent); p = p.parent) {
      if (p.tag == 'a') return p;
    }
    final a = h.elements.where((e) => e.tag == 'a').firstOrNull;
    return a != null && _norm(a.textContent) == _norm(h.textContent) ? a : null;
  }

  int linked(HtmlNode box, HtmlNode but) => box.elements
      .where((e) => e.tag == 'a' && elsewhere(e) && !but.contains(e))
      .fold(0, (n, a) => n + countWords(a.textContent));

  const boxes = {'div', 'section', 'aside', 'article', 'ul', 'ol'};
  bool appeals(HtmlNode box, int words) {
    if (forSite == null || words >= 400) return false;
    final says = _clean(box.textContent).toLowerCase();
    return forSite.hasMatch(says) && _weToYou.hasMatch(says);
  }

  bool leadsAway(HtmlNode box, int words) {
    // The smallest that does: the writer's own last words may be beside it.
    if (appeals(box, words)) return !box.elements.any((e) => boxes.contains(e.tag) && appeals(e, countWords(e.textContent)));
    final heads = [for (final e in box.elements) if (_headingTags.contains(e.tag) && _norm(e.textContent).isNotEmpty) e];
    if (heads.isEmpty) return false;
    final links = [for (final h in heads) linkOf(h, box)];
    final stories = links.where((a) => a != null && elsewhere(a)).length;
    final first = links.first;
    final opens = _norm(box.textContent).startsWith(_norm(heads.first.textContent));
    if (first != null && opens && (leadsTo(first)?.toString().contains(_asksMoney) ?? false)) return true;
    if (stories > 0) {
      final titled = first == null || !elsewhere(first);
      return stories + (titled ? 1 : 0) == heads.length && heads.length > 1 && words <= 15 + 60 * stories;
    }
    return heads.length == 1 &&
        words <= countWords(heads.first.textContent) + linked(box, heads.first) + 2 &&
        box.elements.any((e) => e.tag == 'a' && !heads.first.contains(e) && elsewhere(e));
  }

  final off = <HtmlNode>[];
  var words = 0;
  for (final box in root.elements) {
    if (!boxes.contains(box.tag) || kept(box)) continue;
    if (off.isNotEmpty && off.last.contains(box)) continue;
    final n = countWords(box.textContent);
    if (n > total ~/ 2 || !leadsAway(box, n)) continue;
    off.add(box);
    words += n;
  }
  if (total - words < 100 || words * 3 > (total - words) * 2) return;
  for (final box in off) {
    box.remove();
  }
}

final _pictureFile = RegExp(r'\.(jpe?g|png|webp|gif|avif)$', caseSensitive: false);
final _weToYou = RegExp(r'(?<!\p{L})(you|your|εσείς|εσύ|σας|σου)(?!\p{L})', unicode: true);
final _asksMoney = RegExp(r'\b(donat(e|ions?)|subscribe|membership)\b', caseSensitive: false);

/// The first large pictures [doc] shows, for a page that names none to be
/// shared with: not in its menus or its foot, nor one that leads to another
/// page (another article's).
List<Uri> _shownPictures(HtmlNode doc, Uri base) {
  final found = <Uri>[];
  for (final img in doc.elements.where((e) => e.tag == 'img')) {
    if (_widthOf(img) < 600) continue;
    var elsewhere = false;
    for (var p = img.parent; p != null && !elsewhere; p = p.parent) {
      final href = p.tag == 'a' ? (p.attr('href') ?? '').toLowerCase() : '';
      elsewhere = const {'nav', 'footer', 'aside'}.contains(p.tag) ||
          (href.isNotEmpty && !href.startsWith('#') && !RegExp(r'\.(jpe?g|png|webp|gif)(\?|$)').hasMatch(href));
    }
    if (elsewhere) continue;
    final src = articleImageUrl(img, base);
    if (src == null) continue;
    found.add(src);
    if (found.length == 2) break;
  }
  return found;
}

// --------------------------------------------------------------- extraction

/// The article in [page], the HTML of [url], picked out the way reader
/// views do: what is never the article goes (navigation, headers and
/// footers, sidebars, scripts, forms, comments, and blocks whose class or
/// id says share, related, subscribe, promo or cookie), the block with the
/// most paragraph text is the article, and its headings, paragraphs,
/// lists, quotes and figures with captions are kept. [fallbackTitle] (what
/// the share named it) is used when the page has no title of its own.
///
/// Throws [ArticleProblem] for a browser check, a sign-in wall and a page
/// with no article on it.
Article extractArticle(String page, {
  required Uri url,
  String? fallbackTitle,
  bool includeImages = false,
  bool webView = false,
  bool allowStub = false,
}) {
  final doc = parseHtml(page);
  if (_isBrowserCheck(doc, page)) throw ArticleProblem(browserCheckMessage, browse: true, shut: url.host);
  if (page.contains('ltx_document')) _tidyPaper(doc, titled: fallbackTitle != null);
  final meta = _Meta.read(doc, url, fallbackTitle);
  final canonical = canonicalArticleUrl(doc, url);
  for (final n in doc.descendants.where((n) => n.isText)) {
    n.text = _cleanInvisible(n.text);
  }
  if (includeImages) _takeSpares(doc, canonical);
  final shown = includeImages ? _shownPictures(doc, canonical) : const <Uri>[];
  if (includeImages) {
    for (final img in doc.elements.where((n) => n.tag == 'img').toList()) {
      final src = articleImageUrl(img, canonical);
      if (src == null) {
        _dropPicture(img);
      } else {
        img.attrs['src'] = src.toString();
      }
    }
  }
  final signIn = _signInPage(doc, url);
  final icons = articleIcons(doc, canonical);
  final pageText = _visibleText(doc);

  _placeStreamed(doc);
  _placeEmbeds(doc, canonical, pictures: includeImages);
  _outOfButtons(doc);
  // While what it may stand for is there to see.
  _prune(doc, _isUnseen);
  _markCaptions(doc);
  _findNotes(doc);
  _prune(doc, (e) => _never.contains(e.tag) ||
      (!includeImages && (e.tag == 'img' || e.tag == 'picture')));
  final fair = _fairNames(doc);
  // The block with the most paragraph text, found before anything else
  // goes: whatever holds it is kept, whatever it is called.
  final densest = _Scores(doc, fair).best;
  _prune(doc, (e) => _isJunk(e, fair) && (densest == null || !e.contains(densest)));
  final scores = _Scores(doc, fair);
  var root = scores.content(doc);
  _takeBoxesOver(root);
  final notes = _tidy(root, meta, fair, canonical, keep: scores.best);
  dropBareLinks(root);
  _linkAddresses(root);
  var text = _plainText(root);
  var words = countWords(text);
  if (words < _minWords && !signIn.byAddress && !signIn.byPassword &&
      !_paywall.hasMatch(pageText) && meta.articleBody != null) {
    final body = HtmlNode.element('article');
    for (final paragraph in meta.articleBody!.split(RegExp(r'\n+'))) {
      if (paragraph.trim().isEmpty) continue;
      body.append(HtmlNode.element('p')..append(HtmlNode.text(_cleanInvisible(paragraph))));
    }
    text = _plainText(body);
    words = countWords(text);
    root = body;
  }
  if ((signIn.byAddress && words < 300) ||
      (signIn.byPassword && words < 60) ||
      (!allowStub && words < 150 && _paywall.hasMatch(pageText))) {
    throw _signIn;
  }
  if (words < _minWords) throw _empty;
  // No part of what is weighed above, nor of what the article says.
  if (notes != null) root.append(notes);

  final language = articleLanguage(text, meta.language);
  final images = <String, Uri>{};
  final (pictures: leads, :opens) =
      includeImages ? _leadPictures(root, meta, canonical, shown) : (pictures: const <Uri>[], opens: false);
  final lead = opens ? null : leads.firstOrNull;
  if (lead != null) images['images/article-0'] = lead;
  final body = (lead == null ? '' : '<figure><img src="images/article-0" alt=""/></figure>\n') +
      _xhtml(root, canonical, images: images);
  return Article(
    title: meta.title,
    byline: meta.byline,
    site: meta.site,
    published: meta.published,
    url: canonical,
    text: text,
    language: language,
    expectedWords: meta.wordCount,
    scholarly: meta.scholarly,
    spare: opens ? [for (final u in leads) if (u != images['images/article-0']) u] : leads.skip(1).toList(),
    webView: webView,
    paywall: (words < 500 && _paywall.hasMatch(pageText)) || (words < 2000 && _cutOff.hasMatch(pageText)),
    images: images,
    icons: icons,
    html: _document(meta.title, meta.byline, _dateline(meta.site, meta.published), body, language: language),
  );
}

/// An article made of [body], XHTML whose pictures are named by the keys of
/// [images], and not read from a page: a thread, a video. [heading] stands
/// over it, and who made it under that when it is [signed].
Article madeArticle({
  required String title,
  required String heading,
  required String byline,
  required bool signed,
  required String site,
  required ({int year, int month, int day})? published,
  required Uri url,
  required String body,
  required Map<String, Uri> images,
  List<Uri> spare = const [],
  List<Uri> icons = const [],
  String? language,
  String? about,
  SavedVideo? video,
}) {
  final text = _plainText(parseHtml('<html><body>$body</body></html>'));
  final tongue = articleLanguage(text, language);
  return Article(
    title: title,
    byline: byline,
    site: site,
    published: published,
    url: url,
    text: text,
    language: tongue,
    images: images,
    spare: spare,
    icons: icons,
    whole: true,
    about: about,
    video: video,
    html: _document(heading, signed ? byline : null, _dateline(site, published), body, language: tongue),
  );
}

/// The words of a piece of HTML, with the line breaks it has.
String plainOfHtml(String html) => _cleanInvisible(parseHtml('<html><body>$html</body></html>').textContent);

String _dateline(String site, ({int year, int month, int day})? published) =>
    ['From $site', if (published != null) dateLabel(published)].join(' · ');

/// Never part of an article: code, styles, forms' controls, media and
/// frames. Image elements are kept only when the reader requests images.
const _never = {
  'script', 'style', 'noscript', 'template', 'link', 'meta', 'head', 'title', 'base', 'iframe', 'frame',
  'frameset', 'object', 'embed', 'applet', 'param', 'canvas', 'svg', 'math', 'video', 'audio', 'source', 'track',
  'map', 'area', 'button', 'input', 'select', 'option', 'optgroup', 'datalist', 'textarea',
  'label', 'output', 'progress', 'meter',
};

/// Never the article, whatever they hold (unless they hold the article).
const _junkTags = {'nav', 'header', 'footer', 'aside', 'form', 'menu', 'dialog'};

const _junkRoles = {
  'navigation', 'banner', 'contentinfo', 'complementary', 'search', 'dialog', 'alertdialog', 'menu', 'menubar',
  'toolbar', 'tablist',
};

/// Words in a class or an id that say a block is not the article.
const _junkWords = {
  'ad', 'ads', 'adslot', 'adunit', 'advert', 'adverts', 'advertisement', 'advertising', 'dfp', 'sponsor',
  'sponsored', 'banner', 'promo', 'promos', 'promoted', 'promotion', 'share', 'shares', 'sharing', 'social',
  'related', 'recommended', 'recommendations', 'recirc', 'trending', 'popular', 'outbrain', 'taboola',
  'subscribe', 'subscription', 'subscriptions', 'newsletter', 'newsletters', 'signup', 'cookie', 'cookies',
  'consent', 'gdpr', 'comment', 'comments', 'commentlist', 'disqus', 'respond', 'replies', 'nav', 'navbar',
  'navigation', 'navbox', 'menu', 'breadcrumb', 'breadcrumbs', 'pagination', 'pager', 'sidebar', 'masthead',
  'header', 'footer', 'toolbar', 'widget', 'widgets', 'popup', 'modal', 'skip', 'editsection',
};

/// The same, run together with another word ("sharebar", "relatedposts").
const _junkStarts = [
  'share', 'social', 'related', 'sponsor', 'advert', 'newsletter', 'subscri', 'cookie', 'breadcrumb', 'sidebar',
  'outbrain', 'taboola', 'recommend', 'promo',
];

/// Words that say a block is the article.
const _goodWords = {
  'article', 'articlebody', 'body', 'content', 'entry', 'main', 'post', 'story', 'text', 'prose', 'blog',
  'hentry', 'markdown', 'storycontent', 'postbody', 'richtext',
};

final _nameWordsCache = Expando<List<String>>();

/// The words of [e]'s class and id: "shareBar c-related-2" is share, bar,
/// c, related.
List<String> _nameWords(HtmlNode e) => _nameWordsCache[e] ??= () {
      final raw = '${e.attr('class') ?? ''} ${e.attr('id') ?? ''}';
      if (raw.trim().isEmpty) return const <String>[];
      // Elementor, which many WordPress sites are made with, calls every
      // block a widget, the article's text too.
      final spaced = raw.replaceAll('elementor-widget', 'elementor').replaceAllMapped(RegExp('([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}');
      return [
        for (final w in spaced.toLowerCase().split(RegExp('[^a-z]+')))
          if (w.isNotEmpty) w,
      ];
    }();

bool _isJunkWord(String w) => _junkWords.contains(w) || (w.length > 5 && _junkStarts.any(w.startsWith));

/// Tags whose class or id can rule them out: blocks, not words in a
/// sentence (a link called "related-link" inside a paragraph stays).
const _namedBlocks = {
  'div', 'section', 'aside', 'ul', 'ol', 'li', 'dl', 'footer', 'header', 'nav', 'form', 'table', 'p', 'figure',
  'article', 'center', 'details',
};

/// Words that rule an element out whatever it is: Wikipedia's "[edit]"
/// links and what it marks as not for print.
const _junkAnywhere = {'editsection', 'noprint'};

/// Whether [e] is no part of the article, by its tag, its role or a word it
/// is called by, but for the words in [fair] (see [_fairNames]).
bool _isJunk(HtmlNode e, Set<String> fair) =>
    _isJunkFor(e, fair) && !(e.tag == 'body' || e.tag == 'html');

bool _isJunkFor(HtmlNode e, Set<String> fair) {
  if (_hidden(e)) return true;
  if (_junkTags.contains(e.tag) && !fair.contains('<${e.tag}>') && !(e.tag == 'aside' && _boxOf(e) != null)) return true;
  final role = e.attr('role')?.trim().toLowerCase();
  if (role != null && _junkRoles.contains(role)) return true;
  final words = _nameWords(e);
  if (words.any(_junkAnywhere.contains)) return true;
  if (!_namedBlocks.contains(e.tag) && !e.tag.contains('-')) return false;
  // Said to be the article's text by the page itself, a block may still be
  // named for the adverts put in it ("entry-content inline-promos").
  if (_isMarkedBody(e)) return false;
  return words.any((w) => _isJunkWord(w) && !fair.contains(w));
}

/// Names that rule a block out however much it holds: what readers wrote
/// under the article can be longer than it, and so can a cookie notice.
const _neverFair = {
  'comment', 'comments', 'commentlist', 'disqus', 'respond', 'replies', 'cookie', 'cookies', 'consent', 'gdpr',
  'popup', 'modal', 'editsection', 'footer', '<footer>', '<nav>', '<menu>', '<dialog>',
};

bool _isApart(HtmlNode e) {
  if (e.tag == 'body' || e.tag == 'html' || !_namedBlocks.contains(e.tag) || _isMarkedBody(e)) return false;
  return _neverFair.contains('<${e.tag}>') || _nameWords(e).any(_neverFair.contains);
}

/// The words of [_junkWords] (and "<header>" and the like for the tags) that
/// say nothing on this page, as most of its paragraphs stand in blocks
/// called by them: "content-sidebar-wrap" round the article and its sidebar
/// both, "newsletter-post", "node--promoted". Left in, they lost all of it.
Set<String> _fairNames(HtmlNode doc) {
  final stats = _Stats(doc);
  final held = <String, int>{};
  var total = 0;
  final stack = <(HtmlNode, Set<String>)>[(doc, const {})];
  while (stack.isNotEmpty) {
    final (e, above) = stack.removeLast();
    var names = above;
    if (e.isElement && e.tag != 'body' && e.tag != 'html') {
      if (_hidden(e)) continue;
      final own = {
        if (_junkTags.contains(e.tag)) '<${e.tag}>',
        if ((_namedBlocks.contains(e.tag) || e.tag.contains('-')) && !_isMarkedBody(e))
          for (final w in _nameWords(e))
            if (_isJunkWord(w)) w,
      };
      if (own.any(_neverFair.contains)) continue;
      if (own.isNotEmpty) names = {...above, ...own};
      if (stats.isParagraph(e)) {
        final len = stats.text[e] ?? 0;
        if (len >= 25 && stats.linkDensity(e) <= 0.5) {
          total += len;
          for (final n in names) {
            held[n] = (held[n] ?? 0) + len;
          }
        }
        continue;
      }
    }
    for (final c in e.children) {
      if (c.isElement || identical(e, doc)) stack.add((c, names));
    }
  }
  return {
    for (final MapEntry(:key, :value) in held.entries)
      if (value >= total * 0.5) key,
  };
}

/// What a page made with React sends late stands hidden at its end
/// (`<div hidden id="S:1">`), and its script puts it where it belongs
/// (`<template id="B:1">`): put there, as a browser shows it.
void _placeStreamed(HtmlNode doc) {
  final late = {
    for (final e in doc.elements)
      if (e.attrs.containsKey('hidden') && _streamed.hasMatch(e.attr('id') ?? '')) e.attr('id')!.substring(2): e,
  };
  if (late.isEmpty) return;
  for (final t in doc.elements.where((e) => e.tag == 'template').toList()) {
    final id = t.attr('id') ?? '';
    final part = _place.hasMatch(id) ? late.remove(id.substring(2)) : null;
    final parent = t.parent;
    if (part == null || parent == null || part.contains(t)) continue;
    part.remove();
    part.attrs.remove('hidden');
    part.parent = parent;
    parent.children[parent.children.indexOf(t)] = part;
    t.parent = null;
  }
  for (final e in late.values) {
    e.attrs.remove('hidden');
  }
}

final _streamed = RegExp(r'^S:[0-9a-f]+$');
final _place = RegExp(r'^[BP]:[0-9a-f]+$');

bool _isMarkedBody(HtmlNode e) => (e.attr('itemprop') ?? '').toLowerCase().contains('articlebody');

final _hiddenStyle = RegExp(r'display\s*:\s*none|visibility\s*:\s*hidden', caseSensitive: false);

bool _hidden(HtmlNode e) =>
    e.attrs.containsKey('hidden') ||
    e.attr('aria-hidden')?.trim().toLowerCase() == 'true' ||
    _hiddenStyle.hasMatch(e.attr('style') ?? '');

/// Take out every element under [root] that [drop] says, with all it holds.
void _prune(HtmlNode root, bool Function(HtmlNode e) drop) {
  final stack = [root];
  while (stack.isNotEmpty) {
    final node = stack.removeLast();
    for (final child in [...node.children]) {
      if (!child.isElement) continue;
      if (drop(child)) {
        child.remove();
      } else {
        stack.add(child);
      }
    }
  }
}

/// [page] with [content], the article as another reader (Mozilla's
/// Readability, or Defuddle) picked it out, for its body: read as any page is, with the
/// title, date and pictures its head names.
String pageWithArticle(String page, String content) {
  final head = RegExp(r'<head[\s>][\s\S]*?</head>', caseSensitive: false).firstMatch(page)?[0] ?? '';
  final lang = RegExp(r'<html[^>]*\slang="([a-zA-Z-]+)"', caseSensitive: false).firstMatch(page)?[1];
  return '<html${lang == null ? '' : ' lang="$lang"'}>$head<body><article itemprop="articleBody">$content</article></body></html>';
}

/// The better of two readings of one page: [own], unless [second] has a
/// good part of the article that it missed. Neither way of picking an
/// article out is right on every site, and they go wrong on different ones.
/// A little more is no better: that is the page's furniture. Nor is a longer
/// text that has little of [own] in it: a short article's page can hold a
/// long list of the site's latest.
Article? fullerArticle(Article? own, Article? second) {
  if (second == null) return own;
  if (own == null) return second.words >= 150 ? second : null;
  if (second.words < own.words * 1.5 || second.words - own.words < 100) return own;
  return own.words < 100 || _shared(own.text, second.text) >= 0.5 ? second : own;
}

/// The one of three readings of a page that the other two are most like:
/// [own], or one of [others]. Each goes wrong on sites of its own, and two
/// seldom go wrong the same way: on a thousand pages whose text is known this
/// read more of them right than any reader alone. With fewer readings, as
/// [fullerArticle].
Article? agreedArticle(Article? own, List<Article> others) {
  if (own == null || others.length < 2) {
    return fullerArticle(own, others.where((a) => a.words >= 150).firstOrNull ?? others.firstOrNull);
  }
  final all = [own, ...others];
  final words = [for (final a in all) _wordCounts(a.text)];
  final scores = [
    for (var i = 0; i < all.length; i++)
      [for (var j = 0; j < all.length; j++) if (j != i) _alike(words[i], words[j])].reduce((a, b) => a + b),
  ];
  var best = 0;
  for (var i = 1; i < all.length; i++) {
    // Ours knows the bylines, notes and pictures best: another must be
    // clearly the one agreed on.
    if (scores[i] > scores[best] + (best == 0 ? 0.1 : 0)) best = i;
  }
  // Two that stop at the first paragraph agree, and are wrong together (on
  // Artforum's pages): words of the article are never given up for less of it.
  final taken = words[best];
  var held = 0, said = 0;
  taken.forEach((w, n) {
    held += math.min(n, words[0][w] ?? 0);
    said += n;
  });
  return all[best].words < own.words && held >= said * 0.9 ? own : all[best];
}

Map<String, int> _wordCounts(String text) {
  final out = <String, int>{};
  for (final m in _aWord.allMatches(text.toLowerCase())) {
    out[m[0]!] = (out[m[0]!] ?? 0) + 1;
  }
  return out;
}

/// How alike two texts are by the words they share: 0 to 1.
double _alike(Map<String, int> a, Map<String, int> b) {
  var shared = 0, all = 0;
  a.forEach((w, n) {
    shared += math.min(n, b[w] ?? 0);
    all += n;
  });
  for (final n in b.values) {
    all += n;
  }
  return all == 0 ? 0 : 2 * shared / all;
}

final _aWord = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// How much of [a] is in [b] too, by its runs of five words: 0 to 1.
double _shared(String a, String b) {
  Set<String> runs(String s) {
    final words = [for (final m in _aWord.allMatches(s.toLowerCase())) m[0]!];
    return {for (var i = 0; i + 5 <= words.length; i++) words.sublist(i, i + 5).join(' ')};
  }

  final own = runs(a);
  return own.isEmpty ? 0 : own.intersection(runs(b)).length / own.length;
}

/// Elements that start a block of their own.
const _blockTags = {
  'p', 'div', 'section', 'article', 'aside', 'header', 'footer', 'nav', 'main', 'ul', 'ol', 'dl', 'li', 'dt', 'dd',
  'table', 'thead', 'tbody', 'tfoot', 'tr', 'td', 'th', 'caption', 'blockquote', 'pre', 'h1', 'h2', 'h3', 'h4',
  'h5', 'h6', 'figure', 'figcaption', 'form', 'fieldset', 'hr', 'address', 'details', 'summary', 'hgroup',
  'center', 'menu', _boxTag,
};

const _headingTags = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

/// Characters a reader sees in [s]: runs of spaces count once, and text that
/// is only spaces (between tags) not at all.
int _visible(String s) {
  var n = 0;
  var space = true;
  var any = false;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c == 0x20 || c == 0x0A || c == 0x09 || c == 0x0D || c == 0x0C || c == 0xA0) {
      if (!space) n++;
      space = true;
    } else {
      n++;
      space = false;
      any = true;
    }
  }
  return any ? n : 0;
}

/// How much text each element holds, how much of it is links, and whether
/// it holds blocks, counted once for the whole tree.
class _Stats {
  _Stats(HtmlNode root) {
    final order = <HtmlNode>[];
    final stack = [root];
    while (stack.isNotEmpty) {
      final n = stack.removeLast();
      order.add(n);
      stack.addAll(n.children);
    }
    // Children come after their parents in [order]: backwards, every
    // child is counted before its parent.
    for (final n in order.reversed) {
      if (n.isText) {
        text[n] = _visible(n.text);
        continue;
      }
      var t = 0;
      var l = 0;
      var b = false;
      for (final c in n.children) {
        t += text[c] ?? 0;
        l += links[c] ?? 0;
        if (c.isElement && _blockTags.contains(c.tag)) b = true;
      }
      if (n.tag == 'a' && n.attrs.containsKey('href')) l = t;
      text[n] = t;
      links[n] = l;
      blocks[n] = b;
    }
  }

  final text = <HtmlNode, int>{};
  final links = <HtmlNode, int>{};
  final blocks = <HtmlNode, bool>{};

  double linkDensity(HtmlNode e) {
    final t = text[e] ?? 0;
    return t == 0 ? 0 : (links[e] ?? 0) / t;
  }

  /// [e] is about to go: what it held no longer counts for what holds it.
  void subtract(HtmlNode e) {
    final t = text[e] ?? 0;
    final l = links[e] ?? 0;
    for (var p = e.parent; p != null; p = p.parent) {
      text[p] = (text[p] ?? 0) - t;
      links[p] = (links[p] ?? 0) - l;
    }
  }

  /// The characters [e] holds itself, outside the blocks in it.
  int ownText(HtmlNode e) => e.children.fold(
      0, (n, c) => n + (c.isElement && (_blockTags.contains(c.tag) || blocks[c] == true) ? 0 : text[c] ?? 0));

  /// A paragraph, or what a page uses as one: a block holding only text.
  bool isParagraph(HtmlNode e) =>
      e.tag == 'p' ||
      e.tag == 'pre' ||
      (const {'div', 'section', 'article', 'td', 'blockquote', 'center'}.contains(e.tag) && blocks[e] == false);
}

const _loose = {'div', 'section', 'article', 'td', 'li', 'blockquote', 'center', 'main'};

/// Each block scored by the paragraph text it holds: a paragraph counts in
/// full for the block it is in, half for the one around that, a quarter for
/// the next. Class and id names and links weigh in.
class _Scores {
  _Scores(HtmlNode root, Set<String> fair) : stats = _Stats(root) {
    void count(HtmlNode? node, int len) {
      var w = 1.0;
      for (var d = 0; d < 3 && node != null && node.isElement;) {
        raw[node] = (raw[node] ?? 0) + w * len;
        // A <section> is a part of the article around it: Wikipedia gives
        // every heading one, and counted as a level each, no section held
        // as much as a collapsed box beside them, which was read alone.
        if (node.tag != 'section') {
          w /= 2;
          d++;
        }
        node = node.parent;
      }
    }

    for (final e in root.elements) {
      if (!stats.isParagraph(e)) {
        // Words set straight in a block among others, a line break between
        // paragraphs; and points that say something.
        final own = _loose.contains(e.tag) ? stats.ownText(e) : 0;
        if (own < 140 || stats.linkDensity(e) > 0.3) continue;
        if (e.tag == 'li') {
          // A list is a part of the article around it, as a section is.
          points.add(e);
          count(e.parent?.parent, own);
        } else {
          count(e, own);
        }
        continue;
      }
      final len = stats.text[e] ?? 0;
      if (len < 25 || stats.linkDensity(e) > 0.5) continue;
      paragraphs.add(e);
      count(e.parent, len);
    }
    // A block in one that is no part of the article is none either: the notes
    // in "essay-footer", a comment's own words.
    final apart = <HtmlNode, bool>{};
    bool isApart(HtmlNode e) =>
        apart[e] ??= _isApart(e) || (e.parent != null && e.parent!.isElement && isApart(e.parent!));
    var top = 0.0;
    for (final MapEntry(key: e, value: s) in raw.entries) {
      final f = s *
          _nameFactor(e) *
          (1 - stats.linkDensity(e)) *
          (_isJunk(e, fair) || isApart(e) ? 0.2 : 1);
      if (f > top) {
        top = f;
        best = e;
      }
    }
  }

  final _Stats stats;
  final raw = <HtmlNode, double>{};
  final paragraphs = <HtmlNode>[];

  /// List items that say as much as a paragraph. They lead to no block
  /// beside the article on their own, as an article's notes are such a list.
  final points = <HtmlNode>[];

  /// The block with the most paragraph text.
  HtmlNode? best;

  /// The article: [best], or a block above it when that gathers paragraphs
  /// from beside it too (an article split into several blocks, with
  /// headings between). The page's body when it has no paragraphs.
  HtmlNode content(HtmlNode doc) {
    final start = best;
    if (start == null) return doc.elements.where((e) => e.tag == 'body').firstOrNull ?? doc;
    var top = start;
    final mass = raw[start] ?? 0;
    while (true) {
      final up = top.parent;
      if (up == null || !up.isElement || up.tag == 'html') break;
      var other = 0.0;
      for (final p in paragraphs) {
        if (top.contains(p)) continue;
        final d = _depthBelow(up, p);
        if (d > 0 && d <= 3) other += (stats.text[p] ?? 0) / (1 << (d - 1));
      }
      if (other < mass / 4) break;
      top = up;
    }
    return _gathered(_pieces(top));
  }

  /// [top], or the block above it that holds most of what the page says when
  /// [top] has less than half of it: an article made of many blocks, each
  /// deep in wrappers of its own (Squarespace's), or of a part for each thing
  /// it compares. Only whole paragraphs count, not the lines that lead to
  /// other articles, and each once: some pages hold the article twice, for a
  /// phone and for a wide screen.
  HtmlNode _gathered(HtmlNode top) {
    final own = <String>{};
    final said = <HtmlNode>[];
    for (final inside in [true, false]) {
      for (final p in paragraphs.followedBy(points)) {
        if ((stats.text[p] ?? 0) < 100 || stats.linkDensity(p) > 0.2 || top.contains(p) != inside) continue;
        if (own.add(_norm(p.textContent))) said.add(p);
      }
    }
    int mass(HtmlNode e) => said.fold(0, (n, p) => n + (e.contains(p) ? stats.text[p] ?? 0 : 0));
    var found = top;
    var most = mass(top);
    for (var up = top.parent; up != null && up.isElement && up.tag != 'html'; up = up.parent) {
      final m = mass(up);
      if (m < most * 2 || m < most + 1000) continue;
      found = up;
      most = m;
    }
    return found;
  }

  /// [top], or the block that holds it and its like: a long article set out
  /// in several blocks of one make with adverts between them (the New
  /// Yorker's), each some levels down in wrappers of its own. Going up a
  /// level at a time finds nothing beside [top] and stops, and the one block
  /// with the most text was read alone: an article without its first eight
  /// paragraphs. Another such block is known by the tags that lead to its
  /// paragraphs and the names of the block they are in, both the same.
  HtmlNode _pieces(HtmlNode top) {
    final own = [for (final p in paragraphs) if (top.contains(p)) p];
    if (own.isEmpty) return top;
    final model = own.reduce((a, b) => (stats.text[a] ?? 0) >= (stats.text[b] ?? 0) ? a : b);
    // The nearest block around it with a name: with none to go by, any two
    // blocks look alike. Some sites put each paragraph in a bare block of
    // its own, inside a named one.
    var up = 1;
    var holder = model.parent;
    while (holder != null && up < 4 && _blockName(holder).isEmpty) {
      holder = holder.parent;
      up++;
    }
    final names = _blockName(holder);
    if (holder == null || names.isEmpty) return top;
    final inHolder = _pathBelow(holder, model);
    final alike = [
      for (final p in paragraphs)
        if (!top.contains(p))
          if (_above(p, up) case final h? when h.tag == holder.tag && _blockName(h) == names && _pathBelow(h, p) == inHolder)
            p,
    ];
    if (alike.isEmpty) return top;
    final mass = own.fold<int>(0, (n, p) => n + (stats.text[p] ?? 0));
    var found = top;
    for (var here = top.parent; here != null && here.isElement && here.tag != 'html' && here.tag != 'body'; here = here.parent) {
      final around = here;
      final path = _pathBelow(around, model);
      final more = [
        for (final p in alike)
          if (!found.contains(p) && around.contains(p) && _pathBelow(around, p) == path) stats.text[p] ?? 0,
      ].fold<int>(0, (n, x) => n + x);
      if (more >= mass / 6) found = around;
    }
    return found;
  }

  static HtmlNode? _above(HtmlNode node, int levels) {
    HtmlNode? n = node;
    for (var i = 0; i < levels && n != null; i++) {
      n = n.parent;
    }
    return n;
  }

  /// What [e] is called, without the number some sites give each block of
  /// an article ("html_0", "html_1").
  static String _blockName(HtmlNode? e) => (e?.attr('class') ?? '').trim().replaceAll(_blockNumber, '');
  static final _blockNumber = RegExp(r'[-_]\d+(?=\s|$)');

  /// The tags from [ancestor] down to [node].
  static String _pathBelow(HtmlNode ancestor, HtmlNode node) {
    final out = <String>[];
    for (HtmlNode? n = node; n != null && !identical(n, ancestor); n = n.parent) {
      out.add(n.tag);
    }
    return out.join('<');
  }
}

/// How many levels below [ancestor] [node] is: 1 for a child, 0 when it is
/// not below it at all.
int _depthBelow(HtmlNode ancestor, HtmlNode node) {
  var d = 0;
  for (HtmlNode? n = node; n != null; n = n.parent) {
    if (identical(n, ancestor)) return d;
    d++;
  }
  return 0;
}

double _nameFactor(HtmlNode e) {
  var f = 1.0;
  if (_nameWords(e).any(_goodWords.contains)) f *= 1.3;
  if (e.tag == 'article' || _isMarkedBody(e)) f *= 1.3;
  if (e.tag == 'main' || e.attr('role') == 'main') f *= 1.1;
  return f;
}

/// What a page says to those who print it, in one box with each picture.
final _printNotice = RegExp(r'^\s*scroll (through|down) the whole page to (download|load) all images before printing\.?\s*$', caseSensitive: false);

/// Lines that are site furniture wherever they stand.
final _boilerplate = RegExp(
  r'^(advertisement|advert|sponsored|continue reading( below)?|story continues( below)?( advertisement)?|'
  r'read more|related( articles| stories| posts| content)?|print( this)?( article| page| story)|share( this)?( article| story| post)?|'
  r'δείτε επίσης|σχετικά άρθρα|διαβάστε επίσης|διαβάστε περισσότερα|δείτε αυτή τη δημοσίευση στο Instagram\.?|'
  r'sign up( for)?.{0,40}newsletter.*|subscribe( now| today)?|follow us( on)?.{0,40}|'
  r'this article is more than \d+ (years?|months?) old)[.:!]?$',
  caseSensitive: false,
);

/// A whole short block asking for something, in the site's own voice: to
/// sign up, to pay, to follow it, to be put first in Google. Each is held to
/// how such a line begins and to what it asks for, as an article may well be
/// about newsletters or donations.
final _plugs = [
  r'(get|receive|join|sign up (for|to)|subscribe to) (our|the|your) .{0,60}\bnewsletters?'
      r'( (and|for|with|to|in|from|by|delivered|here|today|now)\b.*|[.,!:].*)?',
  r'(?=.*\b(newsletters?|daily|weekly|briefing|inbox)\b).{0,140}[.!?] (sign up|subscribe)( (here|now|today)| (for|to) (our|the) .{0,50})',
  r'if you( have|’ve|\x27ve)? (enjoy(ed)?|like[ds]?|love[ds]?|value) (this|our|what|reading) .{0,80}\b(subscrib|donat|support|becom)ing\b.*',
  r'(thanks|thank you) for reading\b(?=.*\b(subscri(be|bers?|ptions?)|supporters)\b).*',
  r'sign up for (the )?.{0,40}\bnewsletters?\b.{0,160}',
  r'if you( have|’ve|\x27ve)? (enjoy(ed)?|like[ds]?|love[ds]?|value) (this|our|my|what) .{0,60}\b(you should|please|consider|why not)\b.{0,40}\b(subscrib|donat|support|becom)e?\b.*',
  r'we welcome your (comments|letters|thoughts)\b.*',
  r'(sign|log) in or (subscribe|register|sign up|create)\b.{0,60}',
  r'follow .{2,50} on (google news|facebook|twitter|x|instagram|bluesky|threads|linkedin|whatsapp|youtube|tiktok)\b.{0,60}',
  r'(add|make|choose|set) .{2,60}\bpreferred source\b.*',
  // Greek: follow, add to Google, sign up, read all the news.
  r'(x )?ακολουθήστε .{0,60}(google news|facebook|instagram|twitter|viber|tiktok|youtube|linkedin)(?!\p{L}).*',
  r'(προσθέστε|προσθήκη|κάντε|επιλέξτε|ορίστε) .{0,80}(προτιμώμενη πηγή|προτεινόμενη πηγή|στην? google(?!\p{L})).*',
  r'ανακαλύψτε περισσότερα άρθρα στα αποτελέσματα αναζήτησης',
  r'(εγγραφείτε|γραφτείτε|κάντε εγγραφή) .{0,60}newsletter.*',
  r'(διαβάστε|δείτε) όλες τις (τελευταίες )?ειδήσεις.{0,140}',
].map((p) => RegExp('^(?:$p)[.:!…]*\$', caseSensitive: false, unicode: true)).toList();

/// A button that takes the reader to an account or a till.
final _ask = RegExp(
  r'^(subscribe|sign up|donate|support us|become a (member|subscriber|supporter)|join us|εγγραφή|γίνε συνδρομητής)'
  r'( (now|today|here))?[.!]?$',
  caseSensitive: false,
);

/// Whether [e] is a block of the site's own asking (see [_plugs]): one
/// paragraph's worth, as a wrapper is judged by what is in it.
bool _isPlug(HtmlNode e, int len) {
  if (len >= 600 || e.elements.where((d) => !identical(d, e) && _textBlocks.contains(d.tag)).length > 1) return false;
  final raw = _clean(e.textContent);
  return _plugs.any((p) => p.hasMatch(raw));
}

/// Whether [e] is a small box made for a button that asks ([_ask]).
bool _isAskBox(HtmlNode e, int len) =>
    len < 300 &&
    (e.tag == 'div' || e.tag == 'section' || e.tag == 'aside') &&
    countWords(e.textContent) <= 40 &&
    e.elements.any((d) => !identical(d, e) && _ask.hasMatch(_clean(d.textContent)));

/// Words in a class or id that mark a line of who and when.
const _creditWords = {
  'byline', 'author', 'authors', 'dateline', 'date', 'time', 'timestamp', 'published', 'updated', 'pubdate',
  'meta', 'credit', 'credits', 'readtime', 'reading',
};

/// Inside the article: what was missed as junk, the title and the byline
/// again (they head the book), links and lists of links, lines of who and
/// when, furniture ("Advertisement"), bits too short to be text, figures
/// with no caption, and headings left with nothing under them. [keep] (the
/// block with the most paragraph text) and what holds it always stay. What is
/// returned are the writer's own notes, taken out, to stand at its end.
HtmlNode? _tidy(HtmlNode root, _Meta meta, Set<String> fair, Uri url, {HtmlNode? keep}) {
  bool kept(HtmlNode e) => keep != null && e.contains(keep);
  _signsToText(root);
  _prune(root, (e) => _isJunk(e, fair) && !kept(e));
  _prune(root, (e) => (_isPortrait(e) || _isHandle(e) || _isDateline(e)) && !kept(e));
  for (final n in root.descendants.where((n) => n.isText && _printNotice.hasMatch(n.text))) {
    n.text = '';
  }

  // The title, as one of the first headings; or the page's own headline in
  // other words, an h1 before any paragraph.
  final title = _norm(meta.title);
  final opening = root.elements.where((e) => e.tag == 'h1' || e.tag == 'p').firstOrNull;
  if (opening != null && opening.tag == 'h1' && !kept(opening)) {
    opening.remove();
  } else {
    for (final h in root.elements.where((e) => _headingTags.contains(e.tag)).take(3).toList()) {
      final t = _norm(h.textContent);
      if (t.isEmpty || title.isEmpty) continue;
      final close = math.min(t.length, title.length) >= 0.6 * math.max(t.length, title.length);
      if (t == title || (close && (t.contains(title) || title.contains(t)))) {
        h.remove();
        break;
      }
    }
  }
  for (final b in meta.bylineNodes) {
    if (root.contains(b) && !identical(b, root) && !kept(b) && _visible(b.textContent) < 140) b.remove();
  }
  // A pronunciation in phonetic letters ("[ˈrobind̪ɾonat̪ʰ]", marked as such by
  // its language tag) and Wikipedia's audio mark beside it are not for
  // reading out; nor are the lists at an article's end.
  _prune(root, (e) => (e.attr('lang') ?? '').toLowerCase().contains('fonipa') || (e.tag == 'sup' && e.textContent.trim() == 'ⓘ'));
  final notes = _dropBackMatter(root, url);
  _dropStoryBoxes(root, url, meta.site, kept);
  _raiseMarks(root);
  _markTables(root, kept);
  _markBoxes(root, kept);

  // From the innermost blocks out, so each is judged by what is left in it.
  final stats = _Stats(root);
  final byline = meta.byline == null ? null : _norm(meta.byline!);
  // But a box with a button to subscribe goes whole, before the button does.
  for (final e in root.elements.toList()) {
    if (identical(e, root) || kept(e) || !root.contains(e) || !_isAskBox(e, stats.text[e] ?? 0)) continue;
    stats.subtract(e);
    e.remove();
  }
  for (final e in root.elements.toList().reversed) {
    if (kept(e) || !_drop(e, stats, byline)) continue;
    // A space alone in bold still stands between two words.
    if (!_blockTags.contains(e.tag) && e.textContent.contains(RegExp(r'\s')) && _visible(e.textContent) == 0) {
      _replace(e, HtmlNode.text(' '), const []);
      continue;
    }
    stats.subtract(e);
    e.remove();
  }
  final lines = [
    for (final e in root.elements)
      if ((_headingTags.contains(e.tag) || (_blockTags.contains(e.tag) && _hasOwnText(e))) && !kept(e)) e,
  ];
  for (final i in openingDates([for (final e in lines) _clean(e.textContent)])) {
    lines[i].remove();
  }
  final read = [for (final e in lines) if (!_headingTags.contains(e.tag) && root.contains(e)) e];
  if (repeatedOpening([for (final e in read) _clean(e.textContent)]) case (:final from, :final to)) {
    for (final e in read.sublist(from, to)) {
      e.remove();
    }
  }
  _notesAfter(root);
  _markPosts(root);
  _markCredits(root);
  _dropPullQuotes(root);
  _dropEmptyBoxes(root);
  for (final h in root.elements.where((e) => _headingTags.contains(e.tag) && isPassage(_clean(e.textContent))).toList()) {
    _replace(h, HtmlNode.element('p'), h.children);
  }
  _boldHeadings(root);
  _dropBareHeadings(root);
  return notes;
}

/// Headings some sites write as a line in bold with nothing else in it, made
/// headings, so they look like one and a long article has its chapters. Two
/// at the least, with no heading of the page's own among them (its title
/// stands before them, and other stories' after): a single bold line is as
/// likely a notice. Nor where most of what is in bold is no heading, but one
/// side of an interview. Whether there were any.
bool _boldHeadings(HtmlNode root) {
  final found = <HtmlNode>[];
  final all = root.elements.where((e) => e.tag == 'p').toList();
  // What stands under a heading is more of it.
  final under = <HtmlNode>{};
  HtmlNode? last;
  for (final e in root.elements) {
    if (e.tag != 'p' && !_headingTags.contains(e.tag)) continue;
    if (last != null && last.tag != 'p') under.add(e);
    last = e;
  }
  var inBold = 0;
  for (var i = 0; i + 1 < all.length; i++) {
    final p = all[i];
    if (_word.hasMatch(p.textContent) && _inBold(p)) inBold++;
    if (under.contains(p)) continue;
    final raw = _clean(p.textContent);
    if (raw.length < 3 || raw.length > 120 || !_word.hasMatch(raw) || _isByline(raw)) continue;
    if (RegExp(r'[.,:;!…]["”’»)]*$').hasMatch(raw)) continue;
    if (p.elements.any((e) => e.tag == 'img' || e.tag == 'br')) continue;
    if (const {'li', 'td', 'th', 'blockquote', 'figcaption', 'figure'}.contains(p.parent?.tag)) continue;
    if (!_inBold(p) || _inside(p, _boxTag)) continue;
    // A heading heads something: a paragraph, be it one short sentence, and
    // not another bold line.
    final next = _clean(all[i + 1].textContent);
    final words = countWords(next);
    if (words < 15 && (words < 4 || !RegExp(r'[.?!…]["”’»)]*$').hasMatch(next) || _inBold(all[i + 1]))) continue;
    found.add(p);
  }
  if (found.length < 2 || found.length * 2 < inBold) return false;
  final among = root.elements.skipWhile((e) => !identical(e, found.first)).takeWhile((e) => !identical(e, found.last));
  if (among.any((e) => _headingTags.contains(e.tag))) return false;
  for (final p in found) {
    _replace(p, HtmlNode.element('h2'), [HtmlNode.text(_clean(p.textContent))]);
  }
  return true;
}

/// Put [now], holding [children], where [was] stands.
void _replace(HtmlNode was, HtmlNode now, List<HtmlNode> children) {
  final parent = was.parent;
  if (parent == null) return;
  for (final c in children.toList()) {
    now.append(c);
  }
  now.parent = parent;
  parent.children[parent.children.indexOf(was)] = now;
  was.parent = null;
}

/// Whether all [p] says is in bold.
bool _inBold(HtmlNode p) {
  final bold = p.elements
      .where((e) => (e.tag == 'b' || e.tag == 'strong') && !e.elements.any((d) => d.tag == 'b' || d.tag == 'strong'))
      .fold<int>(0, (n, e) => n + _norm(e.textContent).length);
  return bold >= _norm(p.textContent).length;
}

/// A web address written out in a sentence or a note.
final _address = RegExp(r'https?://[^\s<>"“”«»]+', caseSensitive: false);

/// The addresses [root] has written out made links, to be tapped as any
/// other. Whether there were any.
bool _linkAddresses(HtmlNode root) {
  var any = false;
  for (final n in root.descendants.where((n) => n.isText && n.text.contains('://')).toList()) {
    var linked = false;
    for (var p = n.parent; p != null && !linked; p = p.parent) {
      linked = const {'a', 'pre', 'code'}.contains(p.tag);
    }
    final parent = n.parent;
    if (linked || parent == null) continue;
    final pieces = <HtmlNode>[];
    var at = 0;
    for (final m in _address.allMatches(n.text)) {
      // Not the full stop or the bracket the sentence closes with.
      var to = m[0]!;
      while (RegExp(r'[.,;:!?…’\])}]$').hasMatch(to) && !(to.endsWith(')') && ')'.allMatches(to).length <= '('.allMatches(to).length)) {
        to = to.substring(0, to.length - 1);
      }
      if (!(Uri.tryParse(to)?.host.contains('.') ?? false)) continue;
      pieces
        ..add(HtmlNode.text(n.text.substring(at, m.start)))
        ..add(HtmlNode.element('a', {'href': to})..append(HtmlNode.text(to)));
      at = m.start + to.length;
    }
    if (pieces.isEmpty) continue;
    pieces.add(HtmlNode.text(n.text.substring(at)));
    final i = parent.children.indexOf(n);
    parent.children.replaceRange(i, i + 1, [for (final p in pieces) p..parent = parent]);
    n.parent = null;
    any = true;
  }
  return any;
}

/// Lists at an article's end that nobody listens to: Wikipedia's See also,
/// Notes, References, Bibliography, Further reading and External links, and
/// the like elsewhere. Its references became notes only where a marker in
/// the text pointed at them; the rest (about 180 of Tagore's 230) were read
/// out, "Retrieved 12 April 2020" and all. The markers themselves are
/// already passed over in speech.
final _backMatter = RegExp(
  r'^(see also|notes|explanatory notes|references|notes and references|notes and citations|citations|footnotes|sources|cited sources|general and cited sources|bibliography|further reading|external links|works cited|related (articles|pages|links|reading))$',
  caseSensitive: false,
);

String _headingWords(HtmlNode h) => h.textContent.replaceAll(RegExp(r'\s+'), ' ').trim();

bool _isBackMatter(HtmlNode h) => _backMatter.hasMatch(_headingWords(h));

/// Those of them that may be the writer's own notes, not a list of sources.
final _ownNotes = RegExp(r'^(explanatory notes|notes|footnotes|notes and (references|citations))$', caseSensitive: false);

/// Those of [pieces], a list under a heading of [root], that are the notes its
/// text points at: by links, up to the last that one leads to (a page's foot
/// may follow), or by about as many raised numbers. None when it does not.
List<HtmlNode> _pointedAt(HtmlNode root, List<HtmlNode> pieces, Uri url) {
  final held = [for (final p in pieces) if (p.isElement) ...[p, ...p.elements]];
  final ids = {for (final e in held) e.attr('id') ?? e.attr('name')};
  final linked = <String>{};
  final notes = held.where((e) => e.tag == 'li').length;
  final own = held.toSet();
  var raised = 0;
  for (final e in root.elements) {
    if (own.contains(e)) continue;
    if (e.tag == 'sup' && _mark.hasMatch(_clean(e.textContent))) raised++;
    if (e.tag != 'a' || _clean(e.textContent).length > 8) continue;
    final to = _inPage(e.attr('href'), url);
    if (to != null && ids.contains(to.substring(1))) linked.add(to.substring(1));
  }
  if (linked.isEmpty) return notes > 0 && raised * 2 >= notes ? pieces : const [];
  final last = pieces.lastIndexWhere((p) =>
      p.isElement && [p, ...p.elements].any((e) => linked.contains(e.attr('id') ?? e.attr('name'))));
  return pieces.sublist(0, last + 1);
}

/// Drop each [_backMatter] heading and what it heads: the section it opens
/// (Wikipedia gives every heading one), or else what follows it up to the
/// next heading as high. Notes that the text points at ([_ownNotes]) come
/// back in one box, which is shown small and never read out.
HtmlNode? _dropBackMatter(HtmlNode root, Uri url) {
  HtmlNode? kept;
  void drop(HtmlNode h, List<HtmlNode> pieces) {
    final own = _ownNotes.hasMatch(_headingWords(h)) ? _pointedAt(root, pieces, url) : const <HtmlNode>[];
    for (final p in pieces) {
      p.remove();
    }
    if (own.isEmpty) return;
    final box = kept ??= HtmlNode.element('div', {'role': 'doc-endnotes'});
    own.forEach(box.append);
  }

  for (final h in root.elements.where((e) => e.tag == 'h2' || e.tag == 'h3').toList()) {
    if (!root.contains(h) || !_isBackMatter(h)) continue;
    HtmlNode? section;
    for (var p = h.parent; p != null && !identical(p, root); p = p.parent) {
      if (p.tag == 'section') {
        section = p;
        break;
      }
    }
    if (section != null) {
      drop(h, [section]);
      continue;
    }
    // The heading with the wrappers that hold nothing else.
    var top = h;
    while (top.parent != null &&
        !identical(top.parent, root) &&
        top.parent!.children.where((c) => c.isElement || c.text.trim().isNotEmpty).length == 1) {
      top = top.parent!;
    }
    final siblings = top.parent?.children.toList() ?? const <HtmlNode>[];
    // Notes end where the sources begin, which have a turn of their own.
    final own = _ownNotes.hasMatch(_headingWords(h));
    final doomed = [top];
    for (final s in siblings.skip(siblings.indexOf(top) + 1)) {
      final next = !s.isElement
          ? null
          : _headingTags.contains(s.tag)
              ? s
              : s.elements.where((e) => e.tag == 'h1' || e.tag == 'h2' || e.tag == h.tag).firstOrNull;
      if (next != null && (next.tag == 'h1' || next.tag == 'h2' || next.tag == h.tag) && (own || !_isBackMatter(next))) break;
      doomed.add(s);
    }
    drop(h, doomed);
  }
  return kept;
}

/// Whether [e], inside the article, is not part of it (see [_tidy]).
bool _drop(HtmlNode e, _Stats stats, String? byline) {
  final len = stats.text[e] ?? 0;
  // Preserve the short wrappers that hold an illustration, or a table.
  if (e.tag == 'img' || e.tag == _tableTag) return false;
  if (len < 25 && e.elements.any((n) => n.tag == 'img' || n.tag == _tableTag)) return false;
  if (len == 0) return e.tag != 'br' && e.tag != 'hr';
  // A link of the site's own asking, loose between the paragraphs. In a box
  // that asks as a whole, the box goes, with what explains the link.
  final box = e.parent;
  if (e.tag == 'a' && box != null && !_textBlocks.contains(box.tag) && _blockTags.contains(box.tag) && _isPlug(e, len)) {
    return !_isPlug(box, stats.text[box] ?? 0);
  }
  // Words inside a sentence stay ("On <span class="date">3 March</span>,
  // the…"): only whole blocks go.
  if (_headingTags.contains(e.tag) || !_blockTags.contains(e.tag)) return false;
  if (len < 200) {
    final raw = _clean(e.textContent);
    if (_boilerplate.hasMatch(raw)) return true;
    // A count or a symbol on its own ("1.2K", "·"): no word in it.
    if (len < 25 && (e.tag == 'p' || _wrappers.contains(e.tag)) && !_word.hasMatch(raw)) return true;
    if (len < 120 && (_isByline(raw) || (byline != null && _norm(raw) == byline))) return true;
    if (len < 120 && (_nameWords(e).any(_creditWords.contains) || _isCalledByline(e)) && !_holdsProse(e)) return true;
  }
  if (_isPlug(e, len)) return true;
  if (stats.linkDensity(e) > 0.5 && _linkBlocks.contains(e.tag) && !(e.tag == 'p' && _saysMore(e))) return true;
  if (e.tag == 'figure' && !e.elements.any((d) => const {'figcaption', 'img', _tableTag}.contains(d.tag))) return true;
  // A table of data that is not shown as one ([_markTables]: an infobox, one
  // too wide) goes; one laid out to hold the page's text is read for it.
  if (e.tag == 'table' && !_holdsText(e)) return true;
  return len < 25 && _wrappers.contains(e.tag) && !e.elements.any((d) => _textBlocks.contains(d.tag));
}

/// Whether [e] is a site's byline by what its makers call it for themselves,
/// where its class is a string of letters.
bool _isCalledByline(HtmlNode e) =>
    const ['data-testid', 'data-component', 'data-block'].any((k) => (e.attr(k) ?? '').toLowerCase().contains('byline'));

/// Whether paragraph [e] is a sentence with long links in it, not a link
/// with a word or two before it ("Read more: …"). One that names its sources
/// can be mostly links, and went, with the heading over it.
bool _saysMore(HtmlNode e) {
  final own = StringBuffer();
  void walk(HtmlNode n) {
    for (final c in n.children) {
      if (c.isText) {
        own.write(c.text);
      } else if (c.tag == 'a' && c.attrs.containsKey('href')) {
        own.write(' ');
      } else {
        walk(c);
      }
    }
  }

  walk(e);
  return countWords(own.toString()) >= 6;
}

final _word = RegExp(r'\p{L}{2,}', unicode: true);

/// Blocks that are taken out when they are mostly links.
const _linkBlocks = {'ul', 'ol', 'dl', 'li', 'div', 'section', 'p', 'table', 'figure', 'nav'};

/// Blocks that only wrap: too little in one ("5 min read", "Share") is not
/// text.
const _wrappers = {'div', 'section', 'ul', 'ol', 'dl', 'details'};

/// "By Jane Doe", "Written by Jane Doe and John Roe": a byline, not a
/// sentence that starts with "By".
bool _isByline(String raw) {
  final m = RegExp(r'^(by|written by|posted by|words by|text by)\s+(\S)', caseSensitive: false).firstMatch(raw);
  if (m == null) return false;
  final first = m[2]!;
  if (first.toUpperCase() != first || first.toLowerCase() == first) return false;
  final words = countWords(raw);
  return words <= 5 || (words <= 12 && !RegExp(r'[.!?]$').hasMatch(raw));
}

/// Blocks that are text in their own right, even short.
const _textBlocks = {'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'li', 'blockquote', 'pre', 'figcaption', 'dd', 'dt'};

/// Whether table [t] was laid out to hold text: paragraphs, or a long cell.
bool _holdsText(HtmlNode t) => t.elements.any(
      (d) => d.tag == 'p' || ((d.tag == 'td' || d.tag == 'th') && _visible(d.textContent) > 200),
    );

/// Whether [e] holds a sentence or two, not just a name and a date.
bool _holdsProse(HtmlNode e) => e.elements.any((d) => d.tag == 'p') || countWords(e.textContent) > 20;

/// Lower case, letters and digits only: for telling a line from the title.
String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

/// Headings with no text after them before the next heading as high (a
/// "Related" heading whose links went).
void _dropBareHeadings(HtmlNode root) {
  final items = <HtmlNode>[];
  for (final e in root.elements) {
    if (_headingTags.contains(e.tag)) {
      items.add(e);
    } else if (_hasOwnText(e) || e.tag == _tableTag) {
      items.add(e);
    }
  }
  for (var i = 0; i < items.length; i++) {
    final h = items[i];
    if (!_headingTags.contains(h.tag)) continue;
    final level = int.parse(h.tag.substring(1));
    var said = false;
    for (var j = i + 1; j < items.length; j++) {
      final next = items[j];
      if (_headingTags.contains(next.tag)) {
        if (int.parse(next.tag.substring(1)) <= level) break;
        continue;
      }
      if (!h.contains(next)) {
        said = true;
        break;
      }
    }
    if (!said) h.remove();
  }
}

/// Whether [e] has words of its own, not only inside other blocks.
bool _hasOwnText(HtmlNode e) {
  if (_headingTags.contains(e.tag)) return false;
  for (final c in e.children) {
    if (c.isText && c.text.trim().isNotEmpty) return true;
    if (c.isElement && !_blockTags.contains(c.tag) && c.textContent.trim().isNotEmpty) return true;
  }
  return false;
}

/// An address on its own at the start of a line of text, and what follows.
final _leadingAddress = RegExp(r'^\s*(https?://[^\s<>"“”]+|www\.[^\s<>"“”]+)(\s+|$)', caseSensitive: false);

/// Whether what follows an address is a line of its own that the address was
/// only the link of ("https://… From Better Harvests to Bouillon"), not the
/// rest of a sentence about it ("https://… is down").
bool _startsAfresh(String rest) {
  final first = RegExp(r'[\p{L}\p{N}]', unicode: true).firstMatch(rest)?[0];
  return first == null || first.toLowerCase() != first || RegExp(r'^\s*[“"‘«]').hasMatch(rest);
}

/// Take out web addresses written out where a link and its words were pulled
/// apart: a block that is nothing but an address, and an address that opens
/// a block whose own words start after it. One inside a sentence stays.
void dropBareLinks(HtmlNode root) {
  for (final e in root.elements.toList()) {
    if (!_hasOwnText(e) && !_headingTags.contains(e.tag)) continue;
    if (!_blockTags.contains(e.tag) || e.elements.any((d) => _blockTags.contains(d.tag))) continue;
    final m = _leadingAddress.firstMatch(e.textContent);
    if (m == null || !_startsAfresh(e.textContent.substring(m.end))) continue;
    if (e.textContent.substring(m.end).trim().isEmpty) {
      if (!e.elements.any((d) => d.tag == 'img')) e.remove();
      continue;
    }
    // The address goes from the text pieces it is written in.
    var left = m.end;
    for (final t in e.descendants.where((n) => n.isText).toList()) {
      if (left <= 0) break;
      final n = t.text.length;
      t.text = n <= left ? '' : t.text.substring(left);
      left -= n;
    }
  }
}

/// [text], words pasted with no look of their own, with the addresses that
/// were pulled apart from their links taken out, as [dropBareLinks] does. A
/// short line one stood over is a heading: it gets a paragraph to itself,
/// not the start of the next one. Also the address, where they are all one
/// page: the page the words came from.
({String text, Uri? source}) withoutBareLinks(String text) {
  final out = <String>[];
  final pages = <String, Uri>{};
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final m = _leadingAddress.firstMatch(lines[i]);
    if (m == null || !_startsAfresh(lines[i].substring(m.end))) {
      out.add(lines[i]);
      continue;
    }
    final url = Uri.tryParse(m[1]!.startsWith('www.') ? 'https://${m[1]}' : m[1]!);
    if (url != null && url.host.isNotEmpty) pages['${url.removeFragment()}'] = url.removeFragment();
    var label = lines[i].substring(m.end).trim();
    if (label.isEmpty && i + 1 < lines.length && lines[i + 1].trim().isNotEmpty &&
        !_leadingAddress.hasMatch(lines[i + 1])) {
      label = lines[++i].trim();
    }
    if (label.isEmpty) continue;
    final heading = label.length <= 100 && !RegExp(r'[.,;:!?…]["”’»]?$').hasMatch(label);
    if (heading && out.isNotEmpty && out.last.trim().isNotEmpty) out.add('');
    out.add(label);
    if (heading) out.add('');
  }
  return (text: out.join('\n').trim(), source: pages.length == 1 ? pages.values.single : null);
}

/// The pictures a page offers for its article, the best first, and the
/// site's icons, for words that came from it without either: its text is
/// not read.
({List<Uri> pictures, List<Uri> icons, String site}) pagePictures(String html, Uri url) {
  final doc = parseHtml(html);
  final base = canonicalArticleUrl(doc, url);
  final meta = _Meta.read(doc, url, null);
  return (
    pictures: _leadPictures(HtmlNode.element('article'), meta, base, _shownPictures(doc, base)).pictures,
    icons: articleIcons(doc, base),
    site: meta.site,
  );
}

/// Take off what a page copied whole has over its headline: "Skip to
/// content", the site's logo, its menu. Gives the headline, or null, with
/// nothing taken off, when there is none, when a sentence stands over it, or
/// when little follows it.
String? _fromHeadline(HtmlNode doc) {
  final h1 = doc.elements.where((e) => e.tag == 'h1' && _clean(e.textContent).isNotEmpty).firstOrNull;
  if (h1 == null) return null;
  final over = <HtmlNode>[];
  var after = 0;
  for (var n = h1; n.parent != null; n = n.parent!) {
    final beside = n.parent!.children;
    final at = beside.indexOf(n);
    over.addAll(beside.take(at).where((s) => !s.isElement || s.tag != 'head'));
    for (final s in beside.skip(at + 1)) {
      after += countWords(_plainText(s));
    }
  }
  var words = 0;
  for (final n in over) {
    for (final line in _plainText(n).split('\n')) {
      final count = countWords(line);
      if (count >= 6 && RegExp(r'[.!?;…]["”’»)]*\s*$').hasMatch(line)) return null;
      words += count;
    }
  }
  if (words > 60 || after < 120) return null;
  for (final n in over) {
    n.remove();
  }
  return _clean(h1.textContent);
}

/// Where a copied page with no address of its own is taken to be.
final nowhere = Uri.parse('https://pasted.invalid/');

/// What a link that shares a page is called, or its site.
final _sharing = RegExp(
    r'(^|[./_-])(share|sharer|sharing|sharearticle|intent|tweet|submit|submitlink|pin|send|save)([./_-]|$)|'
    r'^(api\.whatsapp|wa\.me|t\.me)',
    caseSensitive: false);

/// What is added to an address to tell where it was followed from.
final _tracking = RegExp(r'^(utm_.*|fbclid|gclid|igshid|mc_[ce]id|ref|ref_src|share|smid|via|source|src|cmpid)$', caseSensitive: false);

/// The page [doc] was copied from, told by the links within it; null when
/// none says for sure. A wrong one is worse than none: it is what Open the
/// original opens, and what the article is said to be from.
Uri? copiedFrom(HtmlNode doc) {
  final pages = <String, ({Uri at, Set<String> says})>{};
  final weights = <String, int>{};
  // [what] says it, once each, for [weight].
  void count(String address, String what, int weight) {
    var u = Uri.tryParse(address.trim());
    if (u == null || !const {'http', 'https'}.contains(u.scheme) || u.host.isEmpty) return;
    // A site's front page, and Cloudflare's stand-in for an e-mail address.
    if (u.path.length < 2 || u.path.startsWith('/cdn-cgi/')) return;
    u = u.removeFragment();
    if (u.hasQuery) {
      final kept = {for (final e in u.queryParametersAll.entries) if (!_tracking.hasMatch(e.key)) e.key: e.value};
      u = kept.isEmpty ? Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null, path: u.path) : u.replace(queryParameters: kept);
    }
    final page = '${u.host.replaceFirst('www.', '')}${u.path.endsWith('/') ? u.path.substring(0, u.path.length - 1) : u.path}?${u.query}';
    if (pages.putIfAbsent(page, () => (at: u!, says: {})).says.add(what)) weights[page] = (weights[page] ?? 0) + weight;
  }

  final ids = {for (final e in doc.elements) ...[e.attr('id'), if (e.tag == 'a') e.attr('name')]};
  for (final e in doc.elements) {
    if (_blockTags.contains(e.tag)) {
      if (_leadingAddress.firstMatch(e.textContent)?[1] case final address?) count(address, 'line', 1);
    }
    final to = e.tag == 'a' ? Uri.tryParse(e.attr('href')?.trim() ?? '') : null;
    if (to == null) continue;
    // A link within the page ("…/article#note-1") names it, more so when
    // what it leads to was copied too.
    if (to.hasFragment && to.fragment.isNotEmpty) {
      ids.contains(to.fragment) ? count('$to', to.fragment, 2) : count('$to', 'within', 1);
    }
    // And so does a button that shares it.
    if (to.scheme != 'mailto' && !_sharing.hasMatch(to.host) && !_sharing.hasMatch(to.path)) continue;
    try {
      for (final v in to.queryParametersAll.values.expand((v) => v)) {
        if (RegExp(r'https?://[^\s"<>]+').firstMatch(v)?[0] case final address?) count(address, 'share ${to.host}', 2);
      }
    } on FormatException {
      // An address escaped badly.
    }
  }
  final named = weights.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  if (named.isEmpty || named[0].value < 2 || (named.length > 1 && named[0].value == named[1].value)) return null;
  return pages[named[0].key]!.at;
}

/// The videos of an article's [html] as [pastedDocument] will know them.
String videosAsCopied(String html) => html.replaceAll(' data-href="', ' $_embedHref="');

/// Words copied from a page with their look ([html]), called [title], made
/// ready as an article is: its pictures named to be fetched, addresses
/// pulled apart from their links gone. [url] is the page they came from,
/// [from] or else told by the links within it, when there is one. A whole
/// page copied starts at its headline, which is its title.
({String html, String title, Map<String, Uri> images, Uri? source, String? language, bool changed}) pastedDocument(String html, String title, {Uri? from}) {
  final doc = parseHtml(html);
  final before = _visibleText(doc);
  for (final n in doc.descendants.where((n) => n.isText)) {
    n.text = _cleanInvisible(n.text);
  }
  _placeEmbeds(doc, nowhere, pictures: true);
  _outOfButtons(doc);
  // While what it may stand for is there to see.
  _prune(doc, _isUnseen);
  _markCaptions(doc);
  _findNotes(doc);
  _prune(doc, (e) => _never.contains(e.tag));
  final source = from ?? copiedFrom(doc);
  final headline = _fromHeadline(doc);
  if (headline != null) title = headline;
  final base = source ?? nowhere;
  for (final img in doc.elements.where((n) => n.tag == 'img').toList()) {
    final src = articleImageUrl(img, base);
    if (src == null || src.host == nowhere.host) {
      _dropPicture(img);
    } else {
      img.attrs['src'] = src.toString();
    }
  }
  dropBareLinks(doc);
  _notesAfter(doc);
  _markTables(doc, (_) => false);
  _markPosts(doc);
  _markCredits(doc);
  _dropPullQuotes(doc);
  final headed = _boldHeadings(doc);
  final linked = _linkAddresses(doc);
  final images = <String, Uri>{};
  final body = _xhtml(doc, base, images: images);
  final language = articleLanguage(_plainText(doc), null);
  return (
    html: '<?xml version="1.0" encoding="utf-8"?>\n'
        '<html xmlns="http://www.w3.org/1999/xhtml"${language == null ? '' : ' lang="$language"'}>'
        '<head><meta charset="utf-8"/><title>${_escape(title)}</title></head>\n<body>\n$body\n</body></html>\n',
    title: title,
    images: images,
    source: source,
    language: language,
    changed: headed || linked || _visibleText(doc) != _cleanInvisible(before),
  );
}

// ------------------------------------------------------------------ details

/// The page's title, byline, site and date, from its head (Open Graph,
/// meta tags, schema.org data) and, failing that, its body.
class _Meta {
  _Meta._(this.title, this.byline, this.site, this.published, this.bylineNodes,
      this.language, this.wordCount, this.articleBody, this.pictures, this.scholarly);

  final String title;
  final String? byline;
  final String site;
  final ({int year, int month, int day})? published;

  /// The elements the byline was found in, to leave out of the article.
  final List<HtmlNode> bylineNodes;
  final String? language;
  final int? wordCount;
  final String? articleBody;

  /// The addresses of the pictures the page is shared with, the best first.
  final List<String> pictures;

  /// It gives itself out as a paper: in the names library catalogues and
  /// Google Scholar read, or schema.org's.
  final bool scholarly;

  static _Meta read(HtmlNode doc, Uri url, String? fallbackTitle) {
    final metas = <String, String>{};
    String? pageTitle;
    String? htmlLanguage;
    String? firstH1;
    final ld = <Map<String, Object?>>[];
    final bylineNodes = <HtmlNode>[];
    String? domByline;
    String? timeAttr;
    for (final e in doc.elements) {
      switch (e.tag) {
        case 'meta':
          final key = (e.attr('property') ?? e.attr('name') ?? e.attr('itemprop') ?? '').trim().toLowerCase();
          final content = e.attr('content')?.trim();
          if (key.isNotEmpty && content != null && content.isNotEmpty) metas.putIfAbsent(key, () => content);
        case 'html':
          htmlLanguage = e.attr('lang') ?? e.attr('xml:lang');
        case 'title':
          pageTitle ??= _clean(e.textContent);
        case 'h1':
          firstH1 ??= _clean(e.textContent);
        case 'script':
          if ((e.attr('type') ?? '').toLowerCase().contains('ld+json')) ld.addAll(_linkedData(e.textContent));
        case 'time':
          timeAttr ??= e.attr('datetime');
      }
      // Who wrote it, from the body: a rel=author link, schema.org's
      // author, or a block called byline or author.
      if (domByline == null) {
        final rel = (e.attr('rel') ?? '').toLowerCase().split(' ').contains('author');
        final prop = (e.attr('itemprop') ?? '').toLowerCase().split(' ').contains('author');
        final named = const {'div', 'p', 'span', 'section', 'address'}.contains(e.tag) &&
            _nameWords(e).any((w) => w == 'byline' || w == 'author' || w == 'authors');
        if ((rel || prop || named) && !_inComments(e)) {
          // The line it stands in, which goes with it: a byline is a short
          // line of its own, not a name in a sentence.
          var line = e;
          while (!_blockTags.contains(line.tag) && line.parent != null && line.parent!.isElement) {
            line = line.parent!;
          }
          final t = _cleanByline(_clean(e.textContent));
          if (t != null && countWords(line.textContent) <= 15) {
            domByline = t;
            bylineNodes.add(line);
          }
        }
      }
    }
    final article = ld.where((m) => _articleTypes.contains(_ldType(m))).firstOrNull ?? const <String, Object?>{};

    final host = url.host.toLowerCase().startsWith('www.') ? url.host.substring(4) : url.host;
    final called = _firstText([metas['og:site_name']]);
    // Failing its own word for itself, the name its pages' titles end in, if
    // its address is that name: "Wikipedia", not the foundation behind it.
    final inFull = called ??
        _clean(pageTitle ?? '').split(_betweenNames).skip(1).where((p) => _hostNames(host).contains(_norm(p))).lastOrNull ??
        _firstText([_ldName(article['publisher']), metas['application-name']]) ??
        host;
    final site = shortSiteName(inFull, host: host);

    // The first that is more than the site's name (some sites give every
    // page their own name as og:title).
    var title = host;
    for (final option in [
      metas['og:title'],
      metas['twitter:title'],
      article['headline'] is String ? article['headline'] as String : null,
      pageTitle,
      firstH1,
      fallbackTitle,
    ]) {
      final t = _withoutSite(_withoutSite(_clean(option ?? ''), inFull, host), site, host);
      if (t.isNotEmpty && _norm(t) != _norm(site) && _norm(t) != _norm(host)) {
        title = t;
        break;
      }
    }
    if (title.length > 200) title = '${title.substring(0, 199).trimRight()}…';

    final byline = _cleanByline(_ldAuthors(article['author'])) ??
        _cleanByline(_notAddress(metas['author'])) ??
        _cleanByline(_notAddress(metas['article:author'])) ??
        _cleanByline(metas['parsely-author'] ?? metas['sailthru.author']) ??
        _cleanByline(metas['byl']) ??
        domByline;

    final date = _dayOf(article['datePublished'] is String ? article['datePublished'] as String : null) ??
        _dayOf(metas['article:published_time']) ??
        _dayOf(metas['datepublished']) ??
        _dayOf(metas['date']) ??
        _dayOf(metas['dc.date']) ??
        _dayOf(metas['dc.date.issued']) ??
        _dayOf(metas['pubdate']) ??
        _dayOf(metas['publish-date']) ??
        _dayOf(metas['parsely-pub-date']) ??
        _dayOf(timeAttr);

    return _Meta._(
      title,
      byline == null || _norm(byline) == _norm(site) ? null : byline,
      site,
      date,
      bylineNodes,
      article['inLanguage'] is String ? article['inLanguage'] as String : htmlLanguage,
      (article['wordCount'] is num ? (article['wordCount'] as num).toInt() : int.tryParse('${article['wordCount'] ?? ''}')),
      article['articleBody'] is String ? article['articleBody'] as String : null,
      [
        for (final p in [
          metas['og:image:secure_url'], metas['og:image'], metas['og:image:url'], metas['twitter:image'],
          metas['twitter:image:src'], _ldPicture(article['image']), _ldPicture(article['thumbnailUrl']),
          for (final e in doc.elements)
            if (e.tag == 'link' && (e.attr('rel') ?? '').toLowerCase() == 'image_src') e.attr('href'),
        ])
          if (p != null && _clean(p).isNotEmpty) _clean(p),
      ],
      _ldType(article) == 'scholarlyarticle' || _paperNames.any(metas.containsKey),
    );
  }
}

const _paperNames = {
  'citation_journal_title', 'citation_doi', 'citation_issn', 'citation_conference_title',
  'citation_dissertation_institution', 'citation_inbook_title', 'citation_arxiv_id', 'prism.publicationname',
};

const _articleTypes = {
  'article', 'newsarticle', 'blogposting', 'reportagenewsarticle', 'analysisnewsarticle', 'opinionnewsarticle',
  'backgroundnewsarticle', 'reviewnewsarticle', 'scholarlyarticle', 'techarticle', 'report', 'socialmediaposting',
  'liveblogposting', 'posting',
};

String _cleanInvisible(String text) =>
    text.replaceAll(RegExp(r'[\u00AD\u200B\u2060\uFEFF]'), '');

String _clean(String s) => _cleanInvisible(s).replaceAll(RegExp(r'\s+'), ' ').trim();

String? _firstText(List<String?> options) {
  for (final o in options) {
    final t = o == null ? '' : _clean(o);
    if (t.isNotEmpty) return t;
  }
  return null;
}

/// What stands between a page's name and its site's, and between a site's
/// name and what it says of itself.
final _betweenNames = RegExp(r'\s+[|\-–—·:•»]\s+');

/// What a site at [host] may be called: "wikipedia" for en.wikipedia.org,
/// "example" for example.com.
Set<String> _hostNames(String host) => {
      for (final label in host.split('.'))
        if (label.length > 3) _norm(label),
    };

/// [site] without what it says of itself after its name: "The Press Project"
/// for "The Press Project - News, Analysis, Radio, Television". [host] tells
/// its name from the rest, when known; else a name comes first, and what is
/// said of it is a list or a sentence.
String shortSiteName(String site, {String host = ''}) {
  final parts = site.split(_betweenNames).map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
  if (parts.length < 2) return site;
  final names = _hostNames(host);
  for (final p in parts) {
    if (names.contains(_norm(p))) return p;
  }
  final rest = parts.skip(1).join(' ');
  final said = rest.contains(',') || countWords(rest) > 3;
  return said && countWords(parts.first) <= 4 && _norm(parts.first).length > 2 && !_homePage.hasMatch(parts.first)
      ? parts.first
      : site;
}

final _homePage = RegExp(r'^(home|home ?page|welcome|αρχική)$', caseSensitive: false, unicode: true);

/// "Why the sky is blue | The Science Site" without " | The Science Site".
String _withoutSite(String title, String site, String host) {
  final separators = _betweenNames;
  final parts = title.split(separators);
  if (parts.length < 2) return title;
  // A site's own name can itself contain a separator (a name and tagline).
  // Compare the entire suffix or prefix before trying the individual parts.
  for (final separator in separators.allMatches(title)) {
    if (_norm(title.substring(separator.end)) == _norm(site)) {
      return title.substring(0, separator.start).trim();
    }
    if (_norm(title.substring(0, separator.start)) == _norm(site)) {
      return title.substring(separator.end).trim();
    }
  }
  final names = {
    _norm(site),
    _norm(host),
    ..._hostNames(host),
  };
  bool isSite(String p) => names.contains(_norm(p));
  // Its name with a part of it beside it: "Aeon Essays", "Opinion The Pier".
  // No sentence that begins with the same word: "Medium is the message".
  bool isPartOfSite(String p) {
    final words = p.trim().split(' ');
    for (var own = 1; own < words.length && words.length < 7; own++) {
      for (final (name, rest) in [
        (words.take(own), words.skip(own)),
        (words.skip(words.length - own), words.take(words.length - own)),
      ]) {
        if (rest.length <= 2 &&
            isSite(name.join(' ')) &&
            rest.every((w) => w == '&' || RegExp(r'^\p{Lu}', unicode: true).hasMatch(w))) {
          return true;
        }
      }
    }
    return false;
  }

  if (isSite(parts.last) || isPartOfSite(parts.last)) return title.substring(0, title.length - parts.last.length).replaceAll(RegExp(r'\s+[|\-–—·:•»]\s*$'), '').trim();
  if (isSite(parts.first)) return title.substring(parts.first.length).replaceFirst(RegExp(r'^\s*[|\-–—·:•»]\s+'), '').trim();
  return title;
}

String? _notAddress(String? s) => s == null || s.contains('://') || s.startsWith('www.') ? null : s;

/// Whether [e] is of the page's comments, or of a form: the box a reader's
/// own name goes in ("comment-form-author") was taken for the author.
bool _inComments(HtmlNode e) {
  for (HtmlNode? p = e; p != null && p.isElement; p = p.parent) {
    if (const {'html', 'body', 'main', 'article'}.contains(p.tag)) return false;
    if (p.tag == 'form' || _nameWords(p).any(const {'comment', 'comments', 'commentlist', 'respond', 'replies'}.contains)) {
      return true;
    }
  }
  return false;
}

/// What a form, or a site that never set it, says for an author.
final _noName = RegExp(r'^(your )?(name|full name|e-?mail|author|admin|administrator|webmaster|website)\s*\*?$', caseSensitive: false);

/// "By Jane Doe | 3 March" as "Jane Doe"; null for what is no name.
String? _cleanByline(String? s) {
  if (s == null) return null;
  var t = _clean(s).replaceFirst(RegExp(r'^(by|written by|posted by|words by|text by|author:?)\s+', caseSensitive: false), '');
  t = t.split(RegExp(r'\s+[|·•—]\s+|\s+-\s+|\n')).first.trim();
  t = t.replaceAll(RegExp(r'[,;:]+$'), '').trim();
  if (t.isEmpty || t.length > 100 || t.contains('://') || _noName.hasMatch(t) || !RegExp(r'\p{L}', unicode: true).hasMatch(t)) return null;
  return t;
}

/// The day at the start of an ISO 8601 date ("2026-03-03T10:00:00Z"), as
/// the site wrote it (not moved to another time zone).
({int year, int month, int day})? _dayOf(String? s) {
  if (s == null) return null;
  final m = RegExp(r'^\s*(\d{4})-(\d{2})-(\d{2})').firstMatch(s);
  if (m == null) return null;
  final year = int.parse(m[1]!);
  final month = int.parse(m[2]!);
  final day = int.parse(m[3]!);
  if (year < 1900 || month < 1 || month > 12 || day < 1 || day > 31) return null;
  return (year: year, month: month, day: day);
}

/// The objects in a JSON-LD block, its @graph opened out.
List<Map<String, Object?>> _linkedData(String json) {
  Object? data;
  try {
    data = jsonDecode(json.trim());
  } on FormatException {
    return const [];
  }
  final out = <Map<String, Object?>>[];
  void add(Object? v) {
    if (v is List) {
      for (final x in v) {
        add(x);
      }
    } else if (v is Map) {
      final m = Map<String, Object?>.from(v);
      out.add(m);
      if (m['@graph'] != null) add(m['@graph']);
    }
  }

  add(data);
  return out;
}

String _ldType(Map<String, Object?> m) {
  final t = m['@type'];
  final first = t is List ? (t.isEmpty ? null : t.first) : t;
  return first is String ? first.toLowerCase() : '';
}

String? _ldPicture(Object? v) => switch (v) {
      String() => v,
      List() => v.isEmpty ? null : _ldPicture(v.first),
      Map() => v['url'] is String ? v['url'] as String : null,
      _ => null,
    };

String? _ldName(Object? v) {
  // Some have the name's link in it, as HTML.
  if (v is String) return v.contains('<') ? v.replaceAll(RegExp('<[^>]*>'), ' ') : v;
  if (v is Map) return v['name'] is String ? _ldName(v['name']) : null;
  if (v is List && v.isNotEmpty) return _ldName(v.first);
  return null;
}

/// "Jane Doe", "Jane Doe and John Roe", "Jane Doe, John Roe and Ann Poe".
String? _ldAuthors(Object? v) {
  final names = [
    for (final a in v is List ? v : [v])
      if (_ldName(a) case final n? when _notAddress(n) != null && _clean(n).isNotEmpty) _clean(n),
  ].take(3).toList();
  if (names.isEmpty) return null;
  if (names.length == 1) return names.single;
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

// ------------------------------------------------------------ walls, checks

final _challengeMarks = RegExp(
  r'<title>\s*(just a moment|attention required|checking your browser|please wait|ddos-guard)|'
  r'cf-browser-verification|/cdn-cgi/challenge-platform/|_cf_chl_opt|cf-turnstile|captcha-delivery\.com|'
  r'px-captcha|enable javascript to (continue|view|access)|please enable javascript',
  caseSensitive: false,
);

/// A bot check (Cloudflare's "Just a moment…", DataDome, PerimeterX)
/// instead of the page.
bool _isBrowserCheck(HtmlNode doc, String page) =>
    _challengeMarks.hasMatch(page.length > 200000 ? page.substring(0, 200000) : page) &&
    countWords(_visibleText(doc)) < 300;

/// Whether a response is a bot check, by its status, headers and the start
/// of its body.
bool isBrowserCheckResponse(int status, Map<String, String> headers, String head) =>
    headers['cf-mitigated'] == 'challenge' || (const {403, 429, 503}.contains(status) && _challengeMarks.hasMatch(head));

final _paywall = RegExp(
  r'\b((sign|log) ?in|register) to (continue|keep reading|read|view|access)|'
  r'subscribe to (continue|keep reading|read)|already a (subscriber|member)\?|'
  r'create a (free )?account to (continue|read|keep reading)|'
  r'this (article|content|story|post) is (only )?(available|for) (to )?(subscribers|members|paid)',
  caseSensitive: false,
);

/// What a page says where it stops short, however much it gave: unlike
/// [_paywall], never only a link at its top.
final _cutOff = RegExp(
  r'\b(want|wish|like) to (continue|keep) reading\?|'
  r'\b(subscribe|sign up|sign in|log in|register|join)( now| today)? to (continue|keep) reading|'
  r'\bsubscribe( now)? to (read (more|on|the (full|rest))|unlock)|'
  r'\bto (continue|keep) reading( this)?( article| story)?,? (please )?(subscribe|sign|log|register)|'
  r'\b(this|the rest of this) (article|post|story|content) is (only )?(available |reserved )?(for|to) (paid |paying )?(subscribers|members)',
  caseSensitive: false,
);

/// Whether the page is a sign-in page: by its address, or by a password
/// box on it.
({bool byAddress, bool byPassword}) _signInPage(HtmlNode doc, Uri url) {
  final path = url.path.toLowerCase();
  final host = url.host.toLowerCase();
  final byAddress =
      RegExp(r'(^|/)(log-?in|sign-?in|signin|auth|sso|session/new|accounts?/log-?in)(/|$|\.)').hasMatch(path) ||
          RegExp(r'^(login|accounts|auth|signin|sso)\.').hasMatch(host);
  final byPassword = doc.elements.any((e) => e.tag == 'input' && (e.attr('type') ?? '').toLowerCase() == 'password');
  return (byAddress: byAddress, byPassword: byPassword);
}

/// The page's words outside scripts and styles, spaces collapsed.
String _visibleText(HtmlNode doc) {
  final out = StringBuffer();
  final stack = [doc];
  while (stack.isNotEmpty) {
    final n = stack.removeLast();
    if (n.isText) {
      out
        ..write(n.text)
        ..write(' ');
      continue;
    }
    if (const {'script', 'style', 'noscript', 'template', 'head'}.contains(n.tag)) continue;
    stack.addAll(n.children.reversed);
  }
  return _clean(out.toString());
}

// ------------------------------------------------------------------ writing

/// Blocks kept as they are.
const _keptBlocks = {
  'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'li', 'dl', 'dt', 'dd', 'blockquote', 'pre', 'figure',
  'figcaption', 'hr', 'div', 'br',
};

/// Words kept as they are.
const _keptInline = {
  'a', 'abbr', 'b', 'bdi', 'bdo', 'cite', 'code', 'dfn', 'em', 'i', 'kbd', 'mark', 'q', 's', 'samp', 'small',
  'span', 'strong', 'sub', 'sup', 'time', 'u', 'var', 'del', 'ins',
};

/// Kept under another name.
const _renamed = {
  'section': 'div', 'article': 'div', 'main': 'div', 'center': 'div', 'address': 'div', 'details': 'div',
  'summary': 'div', 'hgroup': 'div', 'header': 'div', 'footer': 'div', 'font': 'span', 'big': 'span',
  'tt': 'code', 'strike': 's', 'acronym': 'abbr', 'nobr': 'span', _boxTag: 'div',
};

/// [root]'s content as XHTML: only the elements kept above, ids and
/// languages kept (notes are found by them), links kept (a note's marker, a
/// page on the web), a picture's words made its caption, everything escaped
/// so it parses as XML.
String _xhtml(HtmlNode root, Uri url, {Map<String, Uri>? images}) {
  final out = StringBuffer();
  final page = url.removeFragment();
  final captions = _captionsAfter(root);

  // Inside a caption: one run of words, its pictures written before it.
  var flat = false;
  late void Function(HtmlNode n) walk;

  void caption(List<HtmlNode> nodes, {String? to}) {
    flat = true;
    out.write('<figcaption>');
    if (to != null) out.write('<a href="${_escape(to, attr: true)}">');
    nodes.forEach(walk);
    if (to != null) out.write('</a>');
    out.write('</figcaption>');
    flat = false;
  }

  /// [n], a picture with its words, or words that are a picture's.
  void figure(HtmlNode n) {
    final to = n.attr(_embedHref);
    final pictures = [if (n.tag == 'img') n, ...n.elements.where((d) => d.tag == 'img')];
    final says = _clean(n.textContent).isNotEmpty;
    if (pictures.isNotEmpty || to != null) out.write('<figure>');
    for (final p in pictures) {
      if (to != null) p.attrs[_embedHref] = to;
      walk(p);
    }
    if (says) caption([n], to: to);
    if (pictures.isNotEmpty || to != null) out.write('</figure>');
  }

  /// A figure of a picture and its words, not one that sets off a quote, a
  /// table or some code.
  bool pictured(HtmlNode n) =>
      _clean(n.textContent).length <= _longestCaption &&
      !n.elements.any((d) => const {'pre', 'blockquote', 'table', _tableTag, 'ul', 'ol', 'h1', 'h2', 'h3'}.contains(d.tag));

  walk = (HtmlNode n) {
    if (n.isText) {
      out.write(_escape(n.text));
      return;
    }
    if (!n.isElement) {
      n.children.forEach(walk);
      return;
    }
    var tag = n.tag;
    if (flat && (tag == 'img' || _blockTags.contains(tag) || tag == 'br')) {
      if (tag == 'img') return;
      out.write(' ');
      n.children.forEach(walk);
      out.write(' ');
      return;
    }
    if (!flat && pictured(n)) {
      if (tag == 'figure') return figure(n);
      if (tag == 'figcaption' || captions.contains(n) || (_namedCaption(n) && _clean(n.textContent).isNotEmpty)) return figure(n);
    }
    if (tag == 'img') {
      final src = Uri.tryParse(n.attr('src') ?? '');
      if (images == null || src == null || !const {'http', 'https'}.contains(src.scheme)) return;
      final key = 'images/article-${images.length}';
      images[key] = src;
      final to = n.attr(_embedHref);
      final alt = (n.attr('alt') ?? '').trim();
      out.write('<img src="$key" alt="${_saysOnlyFile.hasMatch(alt) ? '' : _escape(alt, attr: true)}"'
          '${to == null ? '' : ' data-href="${_escape(to, attr: true)}"'}/>');
      return;
    }
    if (_cells[n] case (:final rows, :final heads)) {
      out.write('<table data-cells="">');
      for (final (i, row) in rows.indexed) {
        final cell = i < heads ? 'th' : 'td';
        out.write('<tr>${[for (final c in row) '<$cell>${_escape(c)}</$cell>'].join()}</tr>');
      }
      out.write('</table>');
      return;
    }
    if (tag == 'table') {
      // Only tables laid out to hold text are left (see _drop): each cell
      // is a block of its own.
      for (final d in n.elements.where((d) => d.tag == 'td' || d.tag == 'th').toList()) {
        if (d.elements.any((x) => x.tag == 'td' || x.tag == 'th')) continue;
        out.write('<div>');
        d.children.forEach(walk);
        out.write('</div>');
      }
      return;
    }
    if (const {'tr', 'td', 'th', 'thead', 'tbody', 'tfoot', 'caption', 'colgroup', 'col'}.contains(tag)) {
      n.children.forEach(walk);
      return;
    }
    final set = tag == _boxTag ? ' data-box=""' : (tag == 'p' && n.attrs.containsKey(_boxTitle) ? ' data-box-title=""' : '');
    tag = _renamed[tag] ?? tag;
    if (!_keptBlocks.contains(tag) && !_keptInline.contains(tag)) {
      // Anything else (custom elements, wrappers): its content stays.
      n.children.forEach(walk);
      return;
    }
    final attrs = StringBuffer(set);
    final id = n.attr('id') ?? (tag == 'a' ? n.attr('name') : null);
    if (id != null && id.trim().isNotEmpty) attrs.write(' id="${_escape(id.trim(), attr: true)}"');
    final lang = n.attr('lang') ?? n.attr('xml:lang');
    if (lang != null && RegExp(r'^[A-Za-z]{2,3}(-[A-Za-z0-9]{1,8})*$').hasMatch(lang.trim())) {
      attrs.write(' lang="${lang.trim()}"');
    }
    final role = n.attr('role')?.trim().toLowerCase();
    if (role != null && role.startsWith('doc-')) attrs.write(' role="${_escape(role, attr: true)}"');
    final start = tag == 'ol' ? int.tryParse(n.attr('start') ?? '') : null;
    if (start != null) attrs.write(' start="$start"');
    if (tag == 'a') {
      final href = _inPage(n.attr('href'), page) ?? _elsewhere(n.attr('href'), page);
      if (href != null) attrs.write(' href="${_escape(href, attr: true)}"');
      if (href == null && (id == null || id.trim().isEmpty)) {
        n.children.forEach(walk);
        return;
      }
    }
    if (tag == 'br' || tag == 'hr') {
      out.write('<$tag$attrs/>');
      return;
    }
    if (tag == 'span' && attrs.isEmpty) {
      n.children.forEach(walk);
      return;
    }
    out.write('<$tag$attrs>');
    n.children.forEach(walk);
    out.write('</$tag>');
  };

  for (final c in root.children) {
    walk(c);
  }
  return out.toString();
}

/// [href] as a link within the page ("#cite_note-1"), or null for one that
/// leads elsewhere.
String? _inPage(String? href, Uri page) {
  if (href == null) return null;
  final h = href.trim();
  if (h.startsWith('#')) return h.length > 1 ? h : null;
  final Uri to;
  try {
    to = page.resolve(h);
  } on FormatException {
    return null;
  }
  if (!to.hasFragment || to.fragment.isEmpty) return null;
  return to.removeFragment() == page ? '#${to.fragment}' : null;
}

/// [href] as the whole address of another page on the web; null for one that
/// is none ("mailto:", a pasted link within a page nobody named).
String? _elsewhere(String? href, Uri page) {
  final h = href?.trim() ?? '';
  if (h.isEmpty || h.startsWith('#') || h.length > 2000) return null;
  try {
    final to = page.resolve(h);
    return const {'http', 'https'}.contains(to.scheme) && to.host.isNotEmpty && to.host != nowhere.host ? '$to' : null;
  } on FormatException {
    return null;
  }
}

/// What XML cannot hold (most control characters, U+FFFE and U+FFFF), and
/// the noncharacters the documents package marks its own text with.
final _notXml = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]|'
    '[${String.fromCharCode(0xFDD0)}-${String.fromCharCode(0xFDD4)}'
    '${String.fromCharCode(0xFFFE)}${String.fromCharCode(0xFFFF)}]');

String _escape(String s, {bool attr = false}) {
  var t = s.replaceAll(_notXml, '').replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
  if (attr) t = t.replaceAll('"', '&quot;');
  return t;
}

/// The words of [root], a line to a block.
String plainTextOf(HtmlNode root) => _plainText(root);

/// [s] as a page's text.
String escapeHtml(String s) => _escape(s);

/// The article's words, a block a line.
String _plainText(HtmlNode root) {
  final out = StringBuffer();
  void walk(HtmlNode n) {
    if (n.isText) {
      out.write(n.text);
      return;
    }
    final block = _blockTags.contains(n.tag) || n.tag == 'br';
    if (block) out.write('\n');
    n.children.forEach(walk);
    if (block) out.write('\n');
  }

  walk(root);
  return [
    for (final line in out.toString().split('\n'))
      if (_clean(line).isNotEmpty) _clean(line),
  ].join('\n');
}

/// The book's file: the title as its heading, the byline (read), where
/// and when (a caption: shown on the page, not read), then the article.
String _document(String title, String? byline, String dateline, String body, {String? language}) {
  final out = StringBuffer()
    ..write('<?xml version="1.0" encoding="utf-8"?>\n')
    ..write('<html xmlns="http://www.w3.org/1999/xhtml"${language == null ? '' : ' lang="$language"'}>\n<head>\n<meta charset="utf-8"/>\n')
    ..write('<title>${_escape(title)}</title>\n</head>\n<body>\n')
    ..write('<h1>${_escape(title)}</h1>\n');
  if (byline != null) out.write('<p>By ${_escape(byline)}</p>\n');
  out
    ..write('<figcaption>${_escape(dateline)}</figcaption>\n')
    ..write(body)
    ..write('\n</body>\n</html>\n');
  return out.toString();
}

// ------------------------------------------------------------------ fetching

/// What a link led to.
sealed class Fetched {
  const Fetched();
}

/// A web page, as text in its own encoding.
class FetchedPage extends Fetched {
  const FetchedPage({required this.url, required this.html});

  /// Where it was, after any redirects.
  final Uri url;
  final String html;
}

/// A book file (an EPUB, a PDF…), saved in a folder of its own under the
/// incoming folder for the usual import.
class FetchedFile extends Fetched {
  const FetchedFile({required this.path, required this.name, this.mime});

  final String path;
  final String name;
  final String? mime;
}

/// Text in an East Asian legacy encoding, decoded by the platform.
typedef CharsetDecoder = Future<String> Function(Uint8List bytes, String charset);

/// Pages larger than this are not read (a page is rarely over 2 MB).
const _pageLimit = 15 * 1024 * 1024;

/// Book files larger than this are not downloaded.
const _fileLimit = 200 * 1024 * 1024;

/// Files TomeVoice imports, by extension.
const _bookExtensions = {
  'epub', 'pdf', 'djvu', 'djv', 'mobi', 'azw', 'azw3', 'kf8', 'prc', 'pdb', 'fb2', 'docx', 'doc', 'odt', 'rtf', 'txt', 'md',
  'markdown',
};

/// Files TomeVoice imports, by type.
const _bookTypes = {
  'application/pdf': 'pdf',
  'image/vnd.djvu': 'djvu',
  'image/x-djvu': 'djvu',
  'application/epub+zip': 'epub',
  'application/x-mobipocket-ebook': 'mobi',
  'application/vnd.amazon.ebook': 'azw3',
  'application/x-fictionbook+xml': 'fb2',
  'application/x-fictionbook': 'fb2',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document': 'docx',
  'application/msword': 'doc',
  'application/vnd.oasis.opendocument.text': 'odt',
  'application/rtf': 'rtf',
  'text/rtf': 'rtf',
  'text/markdown': 'md',
  'text/x-markdown': 'md',
  'text/plain': 'txt',
};

/// Types a server gives any download; the file's name then says what it is.
const _anyFile = {
  'application/octet-stream', 'binary/octet-stream', 'application/zip', 'application/x-zip-compressed',
  'application/download', 'application/force-download', 'application/x-download',
};

/// What the app says it is to a site that wants to know (see [fetchLink]).
const ownName = 'Anagnost (article reader; Android)';

/// Fetch [url] as the app's sources do (the phone browser's User-Agent,
/// redirects followed one by one with the cookies set along the way), and
/// say what came back: a page, or a book file saved under [incoming] (a
/// link to an EPUB or a PDF imports that book, it is not read as a page).
/// Cookies are not kept afterwards. [legacy] decodes a page in an East
/// Asian legacy encoding.
///
/// A site may turn away what calls itself a browser and does not ask as one
/// (every Wikipedia does, with "too many requests"), and let in what says
/// what it is. So that answer is not taken for a busy site until the app has
/// asked once more by its own name.
///
/// Throws [ArticleProblem] in words for the reader.
Future<Fetched> fetchLink(
  Uri url, {
  required Directory incoming,
  CharsetDecoder? legacy,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..autoUncompress = true;
  // Cookies set along the redirects, by host: a site that sets one and
  // sends the reader on expects it back.
  final jar = <String, Map<String, String>>{};
  var name = Net.userAgent;
  try {
    var uri = url.removeFragment();
    for (var hop = 0; hop < 10; hop++) {
      final req = await client.getUrl(uri).timeout(timeout);
      req.followRedirects = false;
      req.headers
        ..set(HttpHeaders.userAgentHeader, name)
        ..set(HttpHeaders.acceptHeader, 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8')
        ..set(HttpHeaders.acceptLanguageHeader, 'el,en;q=0.9');
      final cookie = [
        for (final MapEntry(key: host, value: values) in jar.entries)
          if (uri.host == host || uri.host.endsWith('.$host'))
            for (final MapEntry(key: k, value: v) in values.entries) '$k=$v',
      ].join('; ');
      if (cookie.isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, cookie);
      final res = await req.close().timeout(timeout);
      try {
        for (final c in res.cookies) {
          final domain = (c.domain ?? uri.host).replaceFirst(RegExp(r'^\.'), '');
          (jar[domain] ??= {})[c.name] = c.value;
        }
      } on Object {
        // A cookie Dart cannot parse is one fewer to send back.
      }
      final location = res.headers.value(HttpHeaders.locationHeader);
      if (res.isRedirect && location != null) {
        await res.drain<void>();
        uri = uri.resolve(location).removeFragment();
        continue;
      }
      if (res.statusCode == HttpStatus.tooManyRequests && name != ownName) {
        await res.drain<void>().timeout(timeout);
        name = ownName;
        continue;
      }
      return await _take(res, uri, incoming: incoming, legacy: legacy, timeout: timeout);
    }
    throw const ArticleProblem('That link went round in circles (too many redirects).');
  } on ArticleProblem {
    rethrow;
  } on Object catch (e) {
    throw ArticleProblem(friendlyError(e));
  } finally {
    client.close(force: true);
  }
}

Future<Fetched> _take(
  HttpClientResponse res,
  Uri url, {
  required Directory incoming,
  required CharsetDecoder? legacy,
  required Duration timeout,
}) async {
  final status = res.statusCode;
  final headers = <String, String>{};
  res.headers.forEach((name, values) => headers[name.toLowerCase()] = values.join(', '));
  final type = (res.headers.contentType?.mimeType ?? '').toLowerCase();

  if (status >= 400 || headers['cf-mitigated'] == 'challenge') {
    final head = await _read(res, 64 * 1024, timeout, cut: true);
    if (isBrowserCheckResponse(status, headers, utf8.decode(head, allowMalformed: true))) {
      throw ArticleProblem(browserCheckMessage, browse: true, shut: url.host);
    }
    throw switch (status) {
      404 || 410 => ArticleProblem('That page was not found (error $status).'),
      401 || 402 || 403 => ArticleProblem('That site would not let Anagnost in (error $status). Open it in your browser instead.',
          browse: true, shut: status == 403 ? url.host : null),
      429 => const ArticleProblem('That site is busy. Try again in a minute.'),
      _ when status >= 500 => ArticleProblem('That site had a problem (error $status). Try again later.'),
      _ => ArticleProblem('The site answered with an error ($status).'),
    };
  }
  if (status < 200 || status >= 300) {
    await res.drain<void>();
    throw ArticleProblem('The site answered with something Anagnost cannot read ($status).');
  }

  final name = _fileName(headers['content-disposition'], url, type);
  final ext = _extension(name);
  final attachment = (headers['content-disposition'] ?? '').toLowerCase().startsWith('attachment');
  final isPage = type == 'text/html' || type == 'application/xhtml+xml';
  if (_bookTypes.containsKey(type) ||
      (_anyFile.contains(type) && _bookExtensions.contains(ext)) ||
      (!isPage && type.isEmpty && _bookExtensions.contains(ext)) ||
      (attachment && _bookExtensions.contains(ext))) {
    return _saveFile(res, incoming, name, type, timeout);
  }
  if (type.startsWith('image/')) throw const ArticleProblem('That link is a picture, not a page to read.');
  if (type.startsWith('video/')) throw const ArticleProblem('That link is a video, not a page to read.');
  if (type.startsWith('audio/')) throw const ArticleProblem('That link is a recording, not a page to read.');
  if (!isPage && type.isNotEmpty && !type.endsWith('xml')) {
    throw const ArticleProblem('That link is not a web page Anagnost can read.');
  }
  final bytes = await _read(res, _pageLimit, timeout);
  final html = await _decode(bytes, headers['content-type'], legacy);
  return FetchedPage(url: url, html: html);
}

/// The body, up to [limit] bytes: past it the page is refused, or with
/// [cut] the rest is left unread.
Future<Uint8List> _read(HttpClientResponse res, int limit, Duration timeout, {bool cut = false}) async {
  final out = BytesBuilder(copy: false);
  await for (final chunk in res.timeout(timeout)) {
    if (out.length + chunk.length > limit) {
      if (!cut) throw const ArticleProblem('That page is too big to read.');
      out.add(chunk.sublist(0, limit - out.length));
      break;
    }
    out.add(chunk);
  }
  return out.takeBytes();
}

Future<FetchedFile> _saveFile(HttpClientResponse res, Directory incoming, String name, String type, Duration timeout) async {
  // A folder of its own, as a picked file gets (see MainActivity.copyIn).
  final slot = Directory('${incoming.path}/${_slotName()}')..createSync(recursive: true);
  final file = File('${slot.path}/$name');
  final sink = file.openWrite();
  var total = 0;
  try {
    await for (final chunk in res.timeout(timeout)) {
      total += chunk.length;
      if (total > _fileLimit) throw const ArticleProblem('That book is too big to download here.');
      sink.add(chunk);
    }
    await sink.close();
  } on Object {
    try {
      await sink.close();
    } on Object {
      // Closing a broken file changes nothing.
    }
    if (slot.existsSync()) slot.deleteSync(recursive: true);
    rethrow;
  }
  return FetchedFile(path: file.path, name: name, mime: type.isEmpty ? null : type);
}

String _slotName() {
  final r = math.Random.secure();
  return [for (var i = 0; i < 16; i++) r.nextInt(16).toRadixString(16)].join();
}

/// The file's name: from the server's Content-Disposition, else the
/// address, with the extension its type says when it has none.
String _fileName(String? disposition, Uri url, String type) {
  String? name;
  if (disposition != null) {
    final star = RegExp(r"filename\*\s*=\s*([^']*)'[^']*'([^;]+)", caseSensitive: false).firstMatch(disposition);
    final plain = RegExp(r'filename\s*=\s*("([^"]*)"|[^;]+)', caseSensitive: false).firstMatch(disposition);
    try {
      name = star != null ? Uri.decodeComponent(star[2]!.trim()) : (plain?[2] ?? plain?[1])?.trim();
    } on ArgumentError {
      name = plain?[2] ?? plain?[1];
    }
  }
  if (name == null || name.isEmpty) {
    final segments = url.pathSegments.where((s) => s.isNotEmpty);
    name = segments.isEmpty ? url.host : segments.last;
  }
  name = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
  if (name.isEmpty) name = 'document';
  if (name.length > 120) name = name.substring(name.length - 120);
  final wanted = _bookTypes[type];
  if (wanted != null &&
      _extension(name) != wanted &&
      !(wanted == 'azw3' && _extension(name).startsWith('azw')) &&
      !(wanted == 'djvu' && _extension(name) == 'djv')) {
    name = '$name.$wanted';
  }
  return name;
}

String _extension(String name) {
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// The page's text in its own encoding: a byte order mark, then the one the
/// server names, then the page's own meta charset, then what the bytes
/// look like (see decodeBytes).
Future<String> _decode(Uint8List bytes, String? contentType, CharsetDecoder? legacy) async {
  final declared = contentType == null
      ? null
      : RegExp(r'charset\s*=\s*"?([^";\s]+)', caseSensitive: false).firstMatch(contentType)?.group(1);
  try {
    return decodeBytes(bytes, declared: declared, markup: true);
  } on LegacyEncodingException catch (e) {
    if (legacy == null) throw ArticleProblem(e.message);
    try {
      return await legacy(bytes, e.charset);
    } on Object {
      throw ArticleProblem(e.message);
    }
  }
}
