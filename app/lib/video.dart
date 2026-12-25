import 'dart:convert';

import 'article.dart';

// A video kept to be watched: its page says what it is called, who made it
// and how long it is, and it plays where it is, on YouTube most often. What
// is said in it can be read by the app's own voice: from its page, when that
// has it written out, or once the reader has had its site show the transcript
// in the app's browser. Its sound stays where it is: YouTube's rules let no
// other app take it.

/// What is known of a saved video.
class SavedVideo {
  const SavedVideo({
    required this.url,
    this.seconds = 0,
    this.words = false,
    this.captions = false,
    this.spoken,
    this.begun = false,
  });

  /// Where it plays.
  final Uri url;

  /// How long it is; 0 when its page does not say.
  final int seconds;

  /// Whether its text is what is said in it; else it is only what its maker
  /// wrote of it.
  final bool words;

  /// Whether it has captions, which its transcript is made of.
  final bool captions;

  /// The language it is spoken in; null when its page does not say.
  final String? spoken;

  /// Whether its reader went to watch it.
  final bool begun;

  /// The page that shows its transcript: YouTube's own, laid out as on a
  /// computer (on a phone it shows none), and in the language of the video:
  /// in another, it shows the words translated. Null when there is none to
  /// show. On another site it is the video's page, which does not say
  /// beforehand whether it has one, or captions.
  Uri? get wordsAt {
    final id = youtubeVideoOf(url);
    if (id == null) return url;
    if (!captions) return null;
    return Uri.https('www.youtube.com', '/watch', {
      'app': 'desktop',
      'v': id,
      if (spoken case final language?) ...{'hl': language, 'persist_hl': '1'},
    });
  }

  SavedVideo copyWith({bool? words, bool? begun}) => SavedVideo(
        url: url,
        seconds: seconds,
        words: words ?? this.words,
        captions: captions,
        spoken: spoken,
        begun: begun ?? this.begun,
      );

  Map<String, Object?> toJson() => {
        'url': '$url',
        if (seconds > 0) 'seconds': seconds,
        if (words) 'words': true,
        if (captions) 'captions': true,
        if (spoken != null) 'spoken': spoken,
        if (begun) 'begun': true,
      };

  static SavedVideo? fromJson(Object? json) {
    if (json is! Map) return null;
    final url = json['url'] is String ? Uri.tryParse(json['url'] as String) : null;
    if (url == null || !url.isScheme('https') && !url.isScheme('http')) return null;
    return SavedVideo(
      url: url,
      seconds: json['seconds'] is int ? json['seconds'] as int : 0,
      words: json['words'] == true,
      captions: json['captions'] == true,
      spoken: json['spoken'] is String ? json['spoken'] as String : null,
      begun: json['begun'] == true,
    );
  }
}

/// How long a video of [seconds] is: "45 s", "30 min", "1h 5m".
String videoLength(int seconds) {
  if (seconds <= 0) return '';
  if (seconds < 60) return '$seconds s';
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '$minutes min';
  final m = minutes % 60;
  return m == 0 ? '${minutes ~/ 60}h' : '${minutes ~/ 60}h ${m}m';
}

/// Which video on YouTube [url] leads to; null for any other address.
String? youtubeVideoOf(Uri url) {
  final to = embeddedAt(url);
  return to == null || to.host != 'www.youtube.com' ? null : to.queryParameters['v'];
}

/// Where a video on YouTube plays, however its address was written.
Uri youtubeAddress(String id) => Uri.https('www.youtube.com', '/watch', {'v': id});

/// Video [url] from [seconds] in; null when its site has no such address.
Uri? videoFrom(Uri url, int seconds) {
  final id = youtubeVideoOf(url);
  return id == null ? null : youtubeAddress(id).replace(queryParameters: {'v': id, if (seconds > 0) 't': '${seconds}s'});
}

/// [seconds] into a video, as its player shows it.
String clockTime(int seconds) {
  String two(int n) => '$n'.padLeft(2, '0');
  final minutes = seconds ~/ 60;
  return minutes < 60 ? '$minutes:${two(seconds % 60)}' : '${minutes ~/ 60}:${two(minutes % 60)}:${two(seconds % 60)}';
}

/// Where a site says, in a few words, what the video at [url] is: YouTube's
/// answer for a page that shows one.
Uri youtubeCard(String id) => Uri.https('www.youtube.com', '/oembed', {'format': 'json', 'url': '${youtubeAddress(id)}'});

/// What the captions of a video are.
enum Captions { none, machine, written }

/// A video, as its page has it.
class VideoPage {
  const VideoPage({
    required this.url,
    required this.title,
    required this.site,
    this.maker,
    this.seconds = 0,
    this.published,
    this.pictures = const [],
    this.icons = const [],
    this.about = '',
    this.said,
    this.language,
    this.captions,
    this.card,
  });

  final Uri url;
  final String title;
  final String site;
  final String? maker;
  final int seconds;
  final ({int year, int month, int day})? published;

  /// Its still, the best first.
  final List<Uri> pictures;
  final List<Uri> icons;

  /// What its maker wrote of it.
  final String about;

  /// What is said in it, when its page has that written out.
  final String? said;
  final String? language;

  /// Null when its page does not say.
  final Captions? captions;

  /// Where its site says more of it than this page does (oEmbed), when the
  /// page did not say how long it is.
  final Uri? card;

  /// With what [json], its site's card of it, adds.
  VideoPage carded(Object? json) {
    if (json is! Map) return this;
    String? text(String key) => json[key] is String && (json[key] as String).trim().isNotEmpty ? (json[key] as String).trim() : null;
    final still = text('thumbnail_url') == null ? null : Uri.tryParse(text('thumbnail_url')!);
    return VideoPage(
      url: url,
      title: title.isEmpty ? text('title') ?? '' : title,
      site: site,
      maker: maker ?? text('author_name'),
      seconds: seconds > 0 ? seconds : (json['duration'] is num ? (json['duration'] as num).round() : 0),
      published: published,
      pictures: pictures.isEmpty && still != null && still.isScheme('https') ? [still] : pictures,
      icons: icons,
      about: about,
      said: said,
      language: language,
      captions: captions,
    );
  }
}

/// The video on the page of YouTube [html]; null when the page tells
/// nothing of it (it asks for consent, or whether a machine is asking).
/// Throws an [ArticleProblem] for a video that is not to be had.
VideoPage? readYoutube(String html, String id) {
  final said = objectAfter(html, 'ytInitialPlayerResponse');
  final it = _map(said?['videoDetails']);
  final title = _text(it?['title']);
  if (it == null || title == null) {
    final state = _map(said?['playabilityStatus']);
    // Its other answers ("LOGIN_REQUIRED") may be about who is asking.
    if (state?['status'] == 'ERROR') {
      throw ArticleProblem('YouTube does not have that video: “${_text(state?['reason']) ?? 'It is unavailable'}”.');
    }
    return null;
  }
  final more = _map(_map(said?['microformat'])?['playerMicroformatRenderer']);
  final listed = _map(_map(said?['captions'])?['playerCaptionsTracklistRenderer']);
  final tracks = [
    for (final t in _list(listed?['captionTracks']))
      if (_map(t) case final track?) track,
  ];
  final written = tracks.where((t) => t['kind'] != 'asr').toList();
  // What it is spoken in: the captions a machine heard say so best, those of
  // its own sound where YouTube has dubbed it as well.
  final heard = tracks.where((t) => t['kind'] == 'asr').toList();
  final own = _ownSound(listed);
  final spoken = heard.where((t) => own != null && _sameTongue(t['languageCode'], own)).firstOrNull ??
      heard.firstOrNull ??
      (written.length == 1 ? written.first : null);
  final stills = [
    ..._stills(more?['thumbnail']),
    ..._stills(it['thumbnail']),
  ];
  final live = it['isLive'] == true;
  return VideoPage(
    url: youtubeAddress(id),
    title: title,
    site: 'YouTube',
    maker: _text(it['author']),
    seconds: live ? 0 : int.tryParse('${it['lengthSeconds']}') ?? 0,
    published: _day(_text(more?['publishDate']) ?? _text(more?['uploadDate'])),
    pictures: {
      ...stills,
      Uri.https('i.ytimg.com', '/vi/$id/hqdefault.jpg'),
    }.toList(),
    about: _text(it['shortDescription']) ?? '',
    language: _text(spoken?['languageCode']),
    captions: tracks.isEmpty ? Captions.none : (written.isEmpty ? Captions.machine : Captions.written),
  );
}

/// The language of the sound a video was made with, where it has others
/// beside it: "en-US" of "en-US.4". Null when it has but one.
String? _ownSound(Map<String, Object?>? captions) {
  final all = [
    for (final t in _list(captions?['audioTracks'])) _text(_map(t)?['audioTrackId']),
  ];
  if (all.length < 2) return null;
  final first = captions?['defaultAudioTrackIndex'];
  final id = all.where((t) => t != null && t.endsWith('.4')).firstOrNull ??
      (first is int && first >= 0 && first < all.length ? all[first] : null);
  return id?.split('.').first;
}

bool _sameTongue(Object? a, String b) => a is String && a.split('-').first.toLowerCase() == b.split('-').first.toLowerCase();

/// The object a page's script gives [name]: `var name = {…};`. Null when
/// there is none, or it is cut short.
Map<String, Object?>? objectAfter(String html, String name) {
  for (final m in RegExp('${RegExp.escape(name)}["\']?\\]?\\s*=\\s*(?=\\{)').allMatches(html)) {
    var depth = 0;
    var quoted = false;
    for (var i = m.end; i < html.length; i++) {
      final c = html.codeUnitAt(i);
      if (quoted) {
        if (c == 0x5C) {
          i++;
        } else if (c == 0x22) {
          quoted = false;
        }
      } else if (c == 0x22) {
        quoted = true;
      } else if (c == 0x7B) {
        depth++;
      } else if (c == 0x7D && --depth == 0) {
        try {
          return _map(jsonDecode(html.substring(m.end, i + 1)));
        } on FormatException {
          break;
        }
      }
    }
  }
  return null;
}

/// A line of a transcript, and when it is said; or, when [heading], what the
/// part of the video that begins there is called.
typedef VideoLine = ({int at, String text, bool heading});

/// The transcript in [html], the page the app's browser makes of what
/// YouTube shows of it (see ArticleBrowserActivity); empty for any other.
List<VideoLine> transcriptIn(String html) {
  if (!html.contains('data-tv-transcript')) return const [];
  return [
    for (final m in RegExp(r'<(p|h2) data-at="([\d:]*)"[^>]*>(.*?)</\1>', dotAll: true).allMatches(html))
      if (plainOfHtml(m[3]!).replaceAll(RegExp(r'\s+'), ' ').trim() case final text when text.isNotEmpty)
        (at: _seconds(m[2]!), text: text, heading: m[1] == 'h2'),
  ];
}

/// "1:02:03" in seconds.
int _seconds(String clock) => clock.split(':').fold(0, (sum, p) => sum * 60 + (int.tryParse(p) ?? 0));

/// What captions say of the sound, and the marks they set round what is sung
/// or said by another: "[Music]", "(applause)", "♪", ">>".
final _sounds = RegExp(r'\[[^\]]{1,40}\]|\((?:music|applause|laughter|laughs|cheering|cheers|silence|μουσική|χειροκρότημα|γέλια)\)|[♪♫]+',
    caseSensitive: false, unicode: true);
final _speaker = RegExp(r'\s*>>+\s*');

/// Who made the captions, in a line before anything is said: "Translator:
/// Ada Field Reviewer: Ben Hill".
final _credits = RegExp(
    r'^((translat(or|ion)|review(er)?|transcri(ber|ption)|captions|subtitles|μετάφραση|επιμέλεια|απομαγνητοφώνηση|υπότιτλοι)( by)?\s*:\s*[^:.!?]{2,60})+$',
    caseSensitive: false,
    unicode: true);

/// Where a sentence has ended.
final _ended = RegExp(r'[.!?…;·]["”’»)\]]*$');

/// [lines] as paragraphs of XHTML. Captions are cut to fit under a picture,
/// not where anything ends: a paragraph ends with a sentence once it is long
/// enough, where someone else speaks, and where nobody has for a while. Each
/// keeps when its words are said, which nothing shows: "0:683 12:690", from
/// its first word at 683 seconds, from its thirteenth at 690 (see SaidTimes).
String transcriptHtml(List<VideoLine> lines) {
  final out = StringBuffer();
  final said = <String>[];
  final marks = <String>[];
  var words = 0;
  void end() {
    if (said.isEmpty) return;
    out.write('<p data-at="${marks.join(' ')}">${escapeHtml(said.join(' '))}</p>\n');
    said.clear();
    marks.clear();
    words = 0;
  }

  for (final (i, l) in lines.indexed) {
    if (l.heading) {
      end();
      final at = lines.skip(i + 1).where((n) => !n.heading).firstOrNull?.at ?? l.at;
      out.write('<h2 data-at="0:$at">${escapeHtml(l.text.replaceFirst(_numbered, ''))}</h2>\n');
      continue;
    }
    if (l.at < 15 && _credits.hasMatch(l.text)) continue;
    final parts = l.text.replaceAll(_sounds, ' ').split(_speaker);
    var count = 0;
    for (final (n, part) in parts.indexed) {
      if (n > 0) end();
      final text = part.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (text.isEmpty) continue;
      said.add(text);
      marks.add('$words:${l.at}');
      final these = text.split(' ').length;
      words += these;
      count += these;
    }
    final next = i + 1 < lines.length ? lines[i + 1] : null;
    // Slower than anyone speaks: there was a silence, or music.
    final silence = next != null && next.at - l.at > count / 1.5 + 5;
    final ended = said.isNotEmpty && _ended.hasMatch(said.last);
    if (words >= (ended ? 60 : 160) || (silence && (ended || words >= 60))) end();
  }
  end();
  return out.toString();
}

/// [said], the whole of a transcript with no times, as paragraphs of XHTML.
String _saidHtml(String said) => transcriptHtml([
      for (final line in said.split(RegExp(r'\s*\n\s*')))
        for (final sentence in line.split(RegExp(r'(?<=[.!?…;·]["”’»)\]]*)\s+')))
          if (sentence.trim().isNotEmpty) (at: 0, text: sentence.trim(), heading: false),
    ]).replaceAll(RegExp(r' data-at="[^"]*"'), '');

/// What YouTube puts before a chapter's name, which may be numbered itself:
/// "Chapter 2: ", in the language its page is in.
final _numbered = RegExp(
    r'^(chapter|κεφάλαιο|kapitel|kapittel|kapitola|chapitre|cap[íi]tulo|capítol|capitolo|capitolul|hoofdstuk|rozdział|luku|bölüm|глава|розділ|поглавље) \d+: ',
    caseSensitive: false,
    unicode: true);

/// Whether [line] is the name of a part, as YouTube writes it.
bool isChapterLine(String line) => line.length <= 200 && _numbered.hasMatch(line);

/// [v] as an article: with [said], or when its page has it written out, what
/// is said in it is its text; without, what its maker wrote of it.
Article videoArticle(VideoPage v, {List<VideoLine> said = const []}) {
  final spoken = said.isEmpty && v.said != null ? _saidHtml(v.said!) : transcriptHtml(said);
  final words = spoken.contains('<p');
  final to = escapeHtml('${v.url}').replaceAll('"', '&quot;');
  final where = 'Watch on ${escapeHtml(v.site)}';
  final length = videoLength(v.seconds);
  final still = v.pictures.isEmpty ? '' : '<img src="images/article-0" alt="" data-href="$to"/>';
  return madeArticle(
    title: v.title,
    heading: v.title,
    byline: v.maker ?? v.site,
    signed: v.maker != null,
    site: v.site,
    published: v.published,
    url: v.url,
    body: '<figure>$still<figcaption><a href="$to">$where</a></figcaption></figure>\n'
        '${words ? spoken : _described(v.about)}',
    images: {if (v.pictures.isNotEmpty) 'images/article-0': v.pictures.first},
    spare: v.pictures.skip(1).toList(),
    icons: v.icons,
    language: v.language,
    video: SavedVideo(
      url: v.url,
      seconds: v.seconds,
      words: words,
      captions: (v.captions ?? Captions.none) != Captions.none,
      spoken: v.language,
    ),
    about: [
      length.isEmpty ? 'A video on ${v.site}.' : 'A video of $length on ${v.site}.',
      if (words)
        'What is said in it is its text, for your voice to read. It also still plays on ${v.site}.'
      else if (v.captions == Captions.none)
        'It has no captions, so the voice has only its description to read. It plays on ${v.site}.'
      else if (v.captions != null)
        'It plays on ${v.site}. “Get its words” opens its page here, to fetch what is said in it for your voice to read.'
            '${v.captions == Captions.machine ? ' A machine wrote its captions, so expect slips in them.' : ''}'
      else
        'It plays on ${v.site}. “Get its words” opens its page here, to fetch what is said in it for your voice to read, '
            'if the page shows a transcript or its video has captions.',
    ].join(' '),
  );
}

/// What a video's maker wrote of it, a paragraph a line, its addresses links.
String _described(String about) {
  final out = StringBuffer();
  for (final line in const LineSplitter().convert(about)) {
    final text = line.trim();
    if (text.isEmpty || !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(text)) continue;
    out.write('<p>');
    var at = 0;
    for (final m in RegExp(r'https?://[^\s<>"]*[^\s<>".,;:!?)\]]').allMatches(text)) {
      final shown = m[0]!.replaceFirst(RegExp(r'^https?://(www\.)?'), '');
      out
        ..write(escapeHtml(text.substring(at, m.start)))
        ..write('<a href="${escapeHtml(m[0]!)}">${escapeHtml(shown)}</a>');
      at = m.end;
    }
    out.write('${escapeHtml(text.substring(at))}</p>\n');
  }
  return out.toString();
}

Map<String, Object?>? _map(Object? o) => o is Map ? Map<String, Object?>.from(o) : null;
List<Object?> _list(Object? o) => o is List ? o : const [];
String? _text(Object? o) {
  // Some of its words come as {"simpleText": …}.
  final s = o is Map ? o['simpleText'] : o;
  return s is String && s.trim().isNotEmpty ? s.trim() : null;
}

/// The addresses of a picture in its sizes, the largest first.
List<Uri> _stills(Object? o) {
  final sizes = [for (final t in _list(_map(o)?['thumbnails'])) if (_map(t) case final still?) still]
    ..sort((a, b) => (b['width'] is int ? b['width'] as int : 0).compareTo(a['width'] is int ? a['width'] as int : 0));
  return [
    for (final t in sizes)
      if (Uri.tryParse('${t['url'] ?? ''}') case final u? when u.isScheme('https')) u,
  ];
}

({int year, int month, int day})? _day(String? s) {
  final at = s == null || s.length < 10 ? null : DateTime.tryParse(s.substring(0, 10));
  return at == null ? null : (year: at.year, month: at.month, day: at.day);
}
