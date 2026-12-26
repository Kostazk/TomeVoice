import 'dart:math' as math;

import 'package:tomevoice_document/tomevoice_document.dart' show countWords;

import 'article.dart';
import 'html_tree.dart';

// An article out of what was copied with "Select all": the page's menus,
// buttons and lists of other stories come with it. The words alone are told
// apart line by line (formText), and a copy that kept its HTML is read as the
// page itself is (articleInCopy). A passage somebody chose, a note or a poem
// is left as it is: nothing is taken out unless what stays is plainly one
// piece of prose with a page's leavings round it.

/// An article found in copied words.
typedef FormedText = ({
  /// Its headline, when there is one over it.
  String? title,

  /// Its words, a paragraph to a line.
  String text,

  /// How many words were left out as the page's own.
  int left,
});

/// An article found in a copied page, with its look: [html] is what goes in
/// a page's body, under the title.
typedef FormedPage = ({String? title, String text, String html, Uri? source, int left});

/// Fewer words of prose than this is a note, not a page.
const _least = 120;

enum _Kind { prose, sentence, line, furniture, ending, comments }

class _Line {
  _Line(this.text) : words = countWords(text) {
    kind = _kindOf(text, words);
  }

  final String text;
  final int words;
  late final _Kind kind;

  bool get prose => kind == _Kind.prose;

  /// What the line says for being in the article, or against it.
  int get weight => switch (kind) {
        _Kind.prose => math.min(words, 80),
        _Kind.sentence => 3,
        _Kind.line => words <= 4 ? -6 : (words <= 12 ? -8 : -4),
        _Kind.furniture => -12,
        _Kind.ending => -50,
        _Kind.comments => -80,
      };
}

final _sentenceEnd = RegExp(r'[.!?;…:]["”’»)\]*\d]*\s*$');

_Kind _kindOf(String text, int words) {
  if (words <= 14) {
    final plain = _plain(text);
    if (_allButtons(plain)) return _Kind.furniture;
    if (_comments.hasMatch(plain)) return _Kind.comments;
    if (_endings.hasMatch(plain)) return _Kind.ending;
    if (_furniture.contains(plain) || _furniturePattern.hasMatch(plain) || plain.isEmpty) return _Kind.furniture;
  }
  final ends = _sentenceEnd.hasMatch(text);
  if (words >= 25 || (words >= 12 && ends)) return _Kind.prose;
  return ends && words >= 4 ? _Kind.sentence : _Kind.line;
}

/// [s] in lower case, with no accents, and no signs or numbers at its ends:
/// "Σχόλια (12)" is "σχολια".
String _plain(String s) {
  final t = s.toLowerCase().split('').map((c) => _unaccented[c] ?? c).join();
  return t
      .replaceAll(RegExp(r'^[^\p{L}\d©]+|[^\p{L}\d]+$', unicode: true), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

const _unaccented = {
  'ά': 'α', 'έ': 'ε', 'ή': 'η', 'ί': 'ι', 'ό': 'ο', 'ύ': 'υ', 'ώ': 'ω', 'ϊ': 'ι', 'ϋ': 'υ', 'ΐ': 'ι', 'ΰ': 'υ', //
  'ς': 'σ', 'é': 'e', 'è': 'e', 'ê': 'e', 'á': 'a', 'à': 'a', 'ç': 'c', 'ü': 'u', 'ö': 'o', 'ä': 'a', 'ñ': 'n',
};

/// What a page's buttons and menus say, whole.
const _furniture = {
  'share', 'share this', 'share this article', 'share this story', 'share this post', 'share article', 'share full article',
  'share options', 'share on facebook', 'share on twitter', 'share on x', 'share on linkedin', 'share on whatsapp',
  'share via email', 'facebook', 'twitter', 'x', 'linkedin', 'whatsapp', 'telegram', 'reddit', 'email', 'e-mail', 'print',
  'messenger', 'viber', 'bluesky', 'threads', 'mastodon', 'pinterest', 'instagram', 'youtube', 'tiktok', 'flipboard', 'rss',
  'copy', 'copy link', 'copy url', 'link copied', 'copied', 'save', 'saved', 'save article', 'save for later', 'bookmark',
  'gift', 'gift this article', 'gift article', 'listen', 'listen to this article', 'listen to article', 'listen to story',
  'subscribe', 'subscribe now', 'sign up', 'sign up now', 'sign in', 'log in', 'login', 'log out', 'register', 'my account',
  'account', 'menu', 'search', 'close', 'home', 'open menu', 'close menu', 'toggle navigation', 'navigation', 'settings',
  'save this story', 'advertisement', 'advertising', 'ad', 'ads', 'sponsored', 'promoted', 'skip', 'skip advertisement', 'skip to content',
  'skip to main content', 'skip to footer', 'back to top', 'top', 'loading', 'follow', 'follow us', 'following', 'unfollow',
  'see more', 'show more', 'more', 'less', 'show less', 'load more', 'next', 'previous', 'prev', 'tweet', 'pin', 'like',
  'liked', 'reply', 'donate', 'support us', 'shop', 'store', 'contact', 'contact us', 'about', 'about us', 'privacy policy',
  'terms of use', 'terms of service', 'cookie policy', 'cookies', 'accept', 'accept all', 'reject', 'reject all', 'expand',
  'view all', 'see all', 'play', 'pause', 'mute', 'unmute', 'text size', 'font size', 'a+', 'a-', 'download pdf', 'pdf',
  'read in app', 'open in app', 'get the app', 'edit', 'permalink', 'source', 'image', 'caption', 'credit', 'image credits',
  'κοινοποιηση', 'κοινοποιηστε', 'κοινοποιησε', 'κοινοποιηστε το', 'μοιραστειτε', 'μοιραστειτε το', 'μοιρασου το', 'μοιρασου',
  'εκτυπωση', 'διαφημιση', 'μενου', 'αναζητηση', 'συνδεση', 'εγγραφη', 'εισοδοσ', 'αρχικη', 'αρχικη σελιδα', 'αντιγραφη',
  'αντιγραφη συνδεσμου', 'ακουστε το αρθρο', 'ακουσε το αρθρο', 'περισσοτερα', 'δειτε περισσοτερα', 'κλεισιμο', 'επικοινωνια',
  'οροι χρησησ', 'πολιτικη απορρητου', 'ακολουθηστε μασ', 'αποδοχη', 'επομενο', 'προηγουμενο', 'επομενο αρθρο',
  'προηγουμενο αρθρο', 'συνδρομητεσ', 'γινετε συνδρομητεσ', 'εφημεριδα', 'ταυτοτητα',
};

/// Whether [plain] is a row of buttons run together: "Bluesky Facebook
/// WhatsApp", "Share via Facebook Share via Twitter".
bool _allButtons(String plain) {
  final words = plain.split(RegExp(r'[^\p{L}]+', unicode: true)).where((w) => w.isNotEmpty).toList();
  final sites = words.where(_sites.contains).length;
  return sites >= 2 && sites + words.where(const {'share', 'via', 'on', 'to', 'copy', 'link', 'post', 'more', 'e', 'mail', 'print'}.contains).length >= words.length * 0.8;
}

const _sites = {
  'facebook', 'twitter', 'x', 'linkedin', 'whatsapp', 'telegram', 'reddit', 'email', 'messenger', 'viber', 'bluesky', 'threads',
  'mastodon', 'pinterest', 'instagram', 'youtube', 'tiktok', 'flipboard', 'tumblr', 'pocket', 'instapaper',
};

/// And what it says with something after it, or a number.
final _furniturePattern = RegExp(
  r'^('
  r'\d+ (min|mins|minute|minutes|λεπτα?|λεπτο|shares?|views?|likes?|προβολεσ)( read| αναγνωσησ?| αναγνωση| read time)?'
  r'|(estimated )?read(ing)? time.*|χρονοσ αναγνωσησ.*'
  r'|(read|see) (more|also|next)(?!\p{L}).*|related:.*|more:.*|also read.*|διαβαστε? (επισησ|ακομα|ακομη|περισσοτερα|εδω|ολοκληρο|σχετικα)(?!\p{L}).*'
  r'|διαβασε (επισησ|ακομα|ακομη|περισσοτερα|εδω)(?!\p{L}).*|δειτε? (επισησ|ακομα|ακομη|εδω|το βιντεο)(?!\p{L}).*'
  r'|(follow|like|find) us (on|at)(?!\p{L}).*|ακολουθησ(τε|ε) (το|τη|την|μασ|στο)(?!\p{L}).*|share (this )?(on|via|to|with)(?!\p{L}).*'
  r'|sign up (for|to)(?!\p{L}).*|subscribe (to|for)(?!\p{L}).*|get (our|the) .*(newsletter|app).*|(join|enter) (your|our) (e-?mail|newsletter).*'
  r'|already a (subscriber|member).*|(this|the) (site|website) uses cookies.*|we use cookies.*'
  r'|©.*|copyright(?!\p{L}).*|all rights reserved.*|image source(?!\p{L}).*|getty images.*'
  r'|(last )?(updated|modified|published)( on| at)?:? ?\d.*|(τελευταια )?(ενημερωση|δημοσιευση|δημοσιευτηκε)(?!\p{L}).{0,40}'
  r'|scroll (down|to)(?!\p{L}).*|(click|tap) (here|to)(?!\p{L}).*|jump to(?!\p{L}).*|continue reading.*|table of contents|in this article|on this page'
  r')$',
  unicode: true,
);

/// What stands over the other stories after an article. Within one it is a
/// box, with more of the article after it.
final _endings = RegExp(
  r'^('
  r'(related|recommended|similar|popular|trending|latest|further|more)( (articles?|stories|story|posts?|reading|news|content|links|topics))?'
  r'|more (from|in|on|by|about|like)(?!\p{L}).{0,50}|most (read|popular|viewed|recent|shared|commented).{0,20}|read next|up next|what to read next'
  r'|you (may|might) (also )?(like|enjoy|be interested in).{0,20}|also (in|on|from)(?!\p{L}).{0,30}|(editor.?s|our|staff) picks?'
  r'|(explore|discover) more.{0,30}|keep reading|recommended for you|from (our|the) (partners|archive|web)|around the web'
  r'|newsletters?|sign up for our newsletter|about the authors?|filed under.*|tags?|topics|categories|tagged( with)?.*|posted in.*'
  r'|σχετικα( (αρθρα|θεματα|νεα|με))?|διαβαστε (επισησ|ακομα|ακομη)|δημοφιλη|τα πιο δημοφιλη|πιο διαβασμενα|περισσοτερα (απο|για|αρθρα)(?!\p{L}).{0,30}'
  r'|ροη( ειδησεων)?|τελευταια( νεα| αρθρα)?|τελευταιεσ ειδησεισ|προτεινομενα|προτασεισ|ετικετεσ|κατηγοριεσ|ακομα στην κατηγορια|αλλα αρθρα.{0,20}'
  r')$',
  unicode: true,
);

final _comments = RegExp(
  r'^(\d+ )?(comments?|responses?|replies|discussion|join the (conversation|discussion)|(leave|post|write|add) (a |your )?(comment|reply)'
  r'|view (all )?(\d+ )?comments|comments are closed|(no|be the first to) comment.{0,10}|σχολια|σχολιο|αφηστε (ενα )?σχολιο|γραψτε (ενα |το )?σχολιο.{0,10}'
  r'|προσθηκη σχολιου|απαντηση|κανενα σχολιο|σχολιασμοσ)( \(?\d+)?$',
  unicode: true,
);

final _months = RegExp(
  r'\b(jan(uary)?|feb(ruary)?|mar(ch)?|apr(il)?|may|june?|july?|aug(ust)?|sept?(ember)?|oct(ober)?|nov(ember)?|dec(ember)?)\b'
  r'|(^|[\s\d])(ιαν|φεβ|μαρ|απρ|μαι|ιουν|ιουλ|αυγ|σεπ|οκτ|νοε|δεκ)',
  unicode: true,
);

/// "24 December 2026, 10:15", "Δευτέρα 3/2/26", "10:42".
bool _isDate(String text, int words) {
  if (words > 12 || !RegExp(r'\d').hasMatch(text)) return false;
  return RegExp(r'\d{1,2}\s*[/.\-]\s*\d{1,2}\s*[/.\-]\s*\d{2,4}|\d{4}-\d{2}-\d{2}').hasMatch(text) ||
      (_months.hasMatch(_plain(text)) && RegExp(r'\d').hasMatch(text) && words <= 10) ||
      RegExp(r'^\W*\d{1,2}[:.]\d{2}\W*$').hasMatch(text);
}

final _byline = RegExp(
  r'^(by|written by|words by|text by|story by|author:?|του|τησ|των|γραφει|γραφουν|απο τον|απο την|απο τουσ|κειμενο:?|συντακτησ:?|επιμελεια:?) \S.{1,70}$',
  unicode: true,
);

bool _isByline(String text, int words) =>
    words <= 10 && !RegExp(r'[.!?;]["”»]?$').hasMatch(text) && _byline.hasMatch(_plain(text)) &&
    // A name follows, not the rest of a sentence.
    RegExp(r'^\S+(\s+\S+)?\s+\p{Lu}', unicode: true).hasMatch(text.trim());

/// The article in [text], copied from a page; null when it is a passage
/// already, or too short to tell.
FormedText? formText(String text) {
  final lines = [
    for (final l in text.replaceAll('\r', '').split('\n'))
      if (l.replaceAll(RegExp(r'\s+'), ' ').trim() case final t when t.isNotEmpty) _Line(t),
  ];
  final prose = lines.where((l) => l.prose).fold(0, (n, l) => n + l.words);
  if (prose < _least) return null;

  // The run of lines that says most for itself.
  var best = 0, bestFrom = 0, bestTo = 0, sum = 0, from = 0;
  for (var i = 0; i < lines.length; i++) {
    if (sum <= 0) {
      sum = 0;
      from = i;
    }
    sum += lines[i].weight;
    if (sum > best) {
      best = sum;
      bestFrom = from;
      bestTo = i + 1;
    }
  }
  // Readers' comments are prose too: it ends where they begin.
  var said = 0;
  for (var i = bestFrom; i < bestTo; i++) {
    if (lines[i].kind == _Kind.comments && said >= _least) {
      bestTo = i;
      break;
    }
    if (lines[i].prose) said += lines[i].words;
  }
  while (bestTo > bestFrom && !lines[bestTo - 1].prose && lines[bestTo - 1].kind != _Kind.sentence) {
    bestTo--;
  }
  // Other prose, as long: several pieces, or one this cannot tell from them.
  if (said < _least || (said < prose * 0.4 && prose < 4 * said + 400 && !_pageLike(lines, bestFrom, bestTo))) return null;

  final (:title, :over) = _titleOver(lines, bestFrom);
  final body = <String>[];
  for (var i = bestFrom; i < bestTo; i++) {
    final l = lines[i];
    if (l.kind == _Kind.furniture || l.kind == _Kind.comments) continue;
    if (l.kind == _Kind.ending) {
      // A box of other stories: its heading, and the few titles under it.
      for (var k = 0; k < 4 && i + 1 < bestTo && !lines[i + 1].prose && lines[i + 1].kind != _Kind.sentence; k++) {
        i++;
      }
      continue;
    }
    body.add(l.text);
  }
  final kept = [...over, ...body];
  final all = lines.fold<int>(0, (n, l) => n + l.words);
  final left = all - countWords(kept.join('\n')) - countWords(title ?? '');
  if (title == null && left <= 0) return null;
  return (title: title, text: kept.join('\n\n'), left: math.max(0, left));
}

/// Whether what is round the article is mostly a page's short lines.
bool _pageLike(List<_Line> lines, int from, int to) {
  var short = 0;
  for (var i = 0; i < lines.length; i++) {
    if (i >= from && i < to) continue;
    if (!lines[i].prose) short++;
  }
  return short >= 25;
}

/// A picture's words, wherever the credit in them stands.
final _pictured = RegExp(
  r'\b(photo(graph)?s?( by|:|/)|photograph|courtesy( of)?|credit:|getty|reuters|afp|eurokinissi|shutterstock|image:|illustration by|via (ap|getty))'
  r'|φωτογραφ[ίι]α',
  caseSensitive: false,
  unicode: true,
);

/// The beginnings of [text]'s longer words, which their endings leave alone.
Set<String> _stems(String text) => {
      for (final w in _plain(text).split(RegExp(r'[^\p{L}\d]+', unicode: true)))
        if (w.length >= 4 && !_common.contains(w)) w.length > 5 ? w.substring(0, 5) : w,
    };

const _common = {
  'this', 'that', 'with', 'from', 'your', 'have', 'will', 'what', 'when', 'they', 'their', 'about', 'more', 'into', 'just',
  'than', 'them', 'then', 'were', 'been', 'story', 'για', 'απο', 'στην', 'στον', 'στισ', 'στουσ', 'αυτο', 'ειναι', 'οταν', 'οπωσ',
};

/// The headline over line [start], and the lines between that belong to the
/// article: what it is about, and who wrote it.
({String? title, List<String> over}) _titleOver(List<_Line> lines, int start) {
  final reach = math.max(0, start - 18);
  // What the article speaks of: its headline speaks of it too, and the
  // site's menus and offers, which stand as near, do not.
  final said = <String>{
    for (final l in lines.skip(start).take(60))
      if (l.prose || l.kind == _Kind.sentence) ..._stems(l.text),
  };
  double scoreOf(int i) {
    final l = lines[i];
    if (l.kind == _Kind.furniture || l.kind == _Kind.ending || l.kind == _Kind.comments) return 0;
    if (l.words < 2 || l.words > 28 || _isDate(l.text, l.words) || _isByline(l.text, l.words)) return 0;
    if (creditLine.hasMatch(l.text) || _pictured.hasMatch(l.text)) return 0;
    final stems = _stems(l.text);
    if (stems.isEmpty) return 0;
    var score = math.min(l.words, 8) * stems.where(said.contains).length / stems.length;
    if (l.words > 16) score -= (l.words - 16) * 0.3;
    if (l.kind == _Kind.sentence && !RegExp(r'[!?;…]["”»]?$').hasMatch(l.text)) score -= 1.5;
    // Said twice, over the article and in the page's trail to it.
    if (l.words >= 3 && lines.where((o) => !identical(o, l) && o.text == l.text).isNotEmpty) score += 1.5;
    return score - (start - 1 - i) * 0.12;
  }

  var at = -1;
  var most = 0.0;
  for (var i = start - 1; i >= reach; i--) {
    final score = scoreOf(i);
    if (score > most) {
      most = score;
      at = i;
    }
  }
  // Two together: the upper is the headline, the lower what is under it.
  for (var i = at - 1; at >= 0 && i >= math.max(0, at - 3); i--) {
    if (lines[i].words >= 3 && scoreOf(i) >= math.max(2, most * 0.5)) {
      at = i;
      break;
    }
  }
  if (at < 0 || most < 2.2) return (title: null, over: const []);
  return (
    title: lines[at].text,
    over: [
      for (var i = at + 1; i < start; i++)
        if (_isByline(lines[i].text, lines[i].words) ||
            (lines[i].words >= 6 &&
                !_isDate(lines[i].text, lines[i].words) &&
                (lines[i].kind == _Kind.line || lines[i].kind == _Kind.sentence) &&
                lines[i].text != lines[at].text))
          lines[i].text,
    ],
  );
}

/// [text] as a page's body, a paragraph to a line: short lines between
/// paragraphs are its headings, and a picture's credit is a caption.
String bodyOfText(String text) {
  final lines = [
    for (final l in text.replaceAll('\r', '').split('\n'))
      if (l.trim().isNotEmpty) _Line(l.trim()),
  ];
  final out = StringBuffer();
  for (final (i, l) in lines.indexed) {
    final before = i > 0 && lines[i - 1].kind != _Kind.line;
    final after = i + 1 < lines.length && lines[i + 1].prose;
    final credit = l.words <= 40 && creditLine.hasMatch(l.text);
    final heading = before &&
        after &&
        !credit &&
        l.words <= 12 &&
        (l.kind == _Kind.line || (l.kind == _Kind.sentence && RegExp(r'[?;]["”»]?$').hasMatch(l.text))) &&
        !_isByline(l.text, l.words) &&
        RegExp(r'^[^\p{L}]*(\p{Lu}|\d)', unicode: true).hasMatch(l.text);
    final tag = heading ? 'h2' : (credit ? 'figcaption' : 'p');
    out.write('<$tag>${escapeHtml(l.text)}</$tag>\n');
  }
  return out.toString();
}

// ------------------------------------------------------- copied with its look

/// What only a whole page has: a copied passage has none of these.
const _pageParts = {'nav', 'header', 'footer', 'aside', 'form', 'button', 'main'};

/// The article in [html], a page copied whole; null when it is a passage, or
/// when no article is found in it.
FormedPage? articleInCopy(String html) {
  final doc = parseHtml(html);
  if (!_wholePage(doc)) return null;
  final Uri at = copiedFrom(doc) ?? nowhere;
  final Article a;
  try {
    a = extractArticle(html, url: at, includeImages: true, allowStub: true);
  } on ArticleProblem {
    return null;
  }
  if (a.words < _least) return null;
  final all = countWords(plainTextOf(doc));
  // After the title, the byline and where it is from, which the copy does
  // not know for sure.
  final start = a.html.indexOf('</figcaption>', a.html.indexOf('<body>'));
  final end = a.html.lastIndexOf('</body>');
  if (start < 0 || end < start) return null;
  var body = a.html.substring(start + '</figcaption>'.length, end).trim();
  a.images.forEach((name, address) {
    body = body.replaceAll('src="$name"', 'src="${escapeHtml('$address').replaceAll('"', '&quot;')}"');
  });
  if (a.byline case final by?) body = '<p>${escapeHtml('By $by')}</p>\n$body';
  final title = _headline(doc, a);
  return (
    title: title,
    text: [if (a.byline case final by?) 'By $by', a.text.replaceAll('\n', '\n\n')].join('\n\n'),
    html: videosAsCopied(body),
    source: at == nowhere ? null : a.url,
    left: math.max(0, all - a.words),
  );
}

bool _wholePage(HtmlNode doc) {
  var parts = 0;
  var links = 0;
  final has = <String>{};
  for (final e in doc.elements) {
    if (_pageParts.contains(e.tag)) {
      parts++;
      has.add(e.tag);
    }
    // A line that is a link and nothing else: a menu's, or a story's.
    if (e.tag == 'li' || e.tag == 'div' || e.tag == 'p') {
      final said = e.textContent.trim();
      final inside = e.elements.where((d) => d.tag == 'a').toList();
      if (inside.length == 1 && said.isNotEmpty && said == inside.single.textContent.trim()) links++;
    }
  }
  // The menu at a page's top and what is at its foot, copied together.
  return parts >= 3 || links >= 12 || has.containsAll(const {'nav', 'footer'});
}

/// The heading the article [a] stands under in the copy.
String? _headline(HtmlNode doc, Article a) {
  String clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
  final about = _stems(a.text);
  String? best;
  var most = 0.0;
  var level = 9;
  for (final h in doc.elements) {
    final n = const {'h1': 1, 'h2': 2, 'h3': 3}[h.tag];
    if (n == null) continue;
    final said = clean(h.textContent);
    final words = countWords(said);
    if (words == 0 || words > 40) continue;
    final kind = _kindOf(said, words);
    if (kind == _Kind.furniture || kind == _Kind.ending || kind == _Kind.comments) continue;
    final stems = _stems(said);
    final score = stems.isEmpty ? 0.3 : stems.where(about.contains).length / stems.length;
    // The highest heading that speaks of what the article does.
    if (n < level && score >= 0.3 || (n == level && score > most + 0.3)) {
      best = said;
      most = score;
      level = n;
    }
    if (level == 1 && most >= 0.5) break;
  }
  return best;
}
