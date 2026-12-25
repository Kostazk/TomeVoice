// The recording a site has made of its own article, read out by a person or
// by a voice of its own: found in the article's page. Few pages have a plain
// link to it; most hand its address to a player, in one of the many ways
// there are to do that. Rather than know the sites, this looks at every
// sound file a page names and at what is said around it, and tells one that
// reads the article from a podcast, an advert or an alarm. What it says is
// judged later, against the article's words (recording_match.dart).

/// A recording of an article, on its site.
class ArticleRecording {
  const ArticleRecording({required this.url, this.ask, this.seconds, this.fromPage});

  /// Where its sound is; null when only its player's service knows.
  final Uri? url;

  /// What to ask that service (see [soundSaidBy]).
  final Uri? ask;

  /// How long it is, when the page says.
  final double? seconds;

  /// The page it was found on: some services want to know.
  final Uri? fromPage;

  ArticleRecording at(Uri url) => ArticleRecording(url: url, ask: ask, seconds: seconds, fromPage: fromPage);

  Map<String, Object?> toJson() => {
        if (url != null) 'url': '$url',
        if (ask != null) 'ask': '$ask',
        if (seconds != null) 'seconds': seconds,
        if (fromPage != null) 'page': '$fromPage',
      };

  static ArticleRecording? fromJson(Object? json) {
    if (json is! Map) return null;
    Uri? uri(String key) => json[key] is String ? _web(json[key] as String, null) : null;
    final url = uri('url'), ask = uri('ask');
    if (url == null && ask == null) return null;
    final seconds = json['seconds'];
    return ArticleRecording(
      url: url,
      ask: ask,
      seconds: seconds is num && seconds > 0 ? seconds.toDouble() : null,
      fromPage: uri('page'),
    );
  }
}

Uri? _web(String address, Uri? page) {
  var url = Uri.tryParse(address.trim());
  if (url == null) return null;
  if (page != null) url = page.resolveUri(url);
  return (url.isScheme('https') || url.isScheme('http')) && url.host.isNotEmpty ? url : null;
}

const _kinds = 'mp3|m4a|m4b|aac|ogg|oga|opus|wav';

final _file = RegExp(
  r'''(?:https?:)?//[^\s"'<>\\()]{4,400}?\.(''' '$_kinds' r''')(?![\w./%-])(?:\?[^\s"'<>\\]*)?''',
  caseSensitive: false,
);
final _element = RegExp(r'''<(?:audio|source)\b[^>]*?\ssrc\s*=\s*["']([^"']+)["'][^>]*>''', caseSensitive: false);

/// What is said of one that reads the article out.
final _reads = RegExp(
  r'\btts|[-_/]tts|tts[-_/]|text.?to.?speech|narrat|voice_?(?:id|name|source)|voice-?over|polly|spoken|'
  r'read.?aloud|audio.?(?:version|article|native)|article.?audio|'
  r'listen(?:ing)? to (?:this|the) (?:article|story|post|essay|piece|page)',
  caseSensitive: false,
);

/// What is said of one that does not.
final _other = RegExp(
  r'podcast|podtrac|podnews|chrt\.fm|libsyn|megaphone|simplecast|omny|buzzsprout|captivate|acast|episode|pronunciation|'
  r'\bintros?\b|audioIntro|jingle|\bdemo\b|\balarm|ringtone|sound_?file|sound.?effect|notification|\bpromo',
  caseSensitive: false,
);

/// The players that hand over only a number of their own.
final _conde = RegExp(r'''https?://[\w.-]*\.cnevids\.com/permalink/narrated/[\w-]+''');
final _eleven = RegExp(r'<div\b[^>]*elevenlabs-audionative-widget[^>]*>', caseSensitive: false);

final _articleData = RegExp(r'"@type"\s*:\s*\[?\s*"[A-Za-z]*(?:Article|Posting)"');

/// The recording of the article on [page], read from [url]: null when it
/// has none, or none that can be told apart. [words]: how many the article
/// has, when it is all there.
ArticleRecording? recordingIn(String page, Uri url, {int? words}) {
  final text = page
      .replaceAll(r'\u002F', '/')
      .replaceAll(r'\/', '/')
      .replaceAll(r'\u0026', '&')
      .replaceAll('&amp;', '&')
      .replaceAll(r'\"', '"')
      .replaceAll('&quot;', '"');
  String around(int from, int to, int before, int after) =>
      text.substring((from - before).clamp(0, text.length), (to + after).clamp(0, text.length));
  final found = <({Uri url, int score, double? seconds, String? post})>[];
  final article = _articleData.hasMatch(text);
  final filmed = <Uri?>{};

  void add(String address, int start, int end, {bool played = false}) {
    final at = _web(address, url);
    if (at == null || at.path.contains('/File:') || (!played && filmed.contains(at))) return;
    final said = around(start, end, 300, 160).replaceFirst(address, '');
    var score = played ? 1 : 0;
    if (_reads.hasMatch('$at')) score += 3;
    if (_reads.hasMatch(said)) score += 2;
    if (article && around(start, start, 200, 0).contains('AudioObject')) score += 3;
    if (_other.hasMatch('$at')) score -= 4;
    if (_other.hasMatch(said)) score -= 2;
    final seconds = _secondsIn(around(start, end, 300, 500), address);
    // Far too long or too short for the article's words.
    if (seconds != null && words != null && words > 0) {
      final pace = words / (seconds / 60);
      if (pace < 60 || pace > 350) return;
    }
    final post = RegExp(r'"post_id"\s*:\s*(\d+)').allMatches(around(start, start, 200, 0)).lastOrNull?[1];
    final had = found.indexWhere((f) => f.url == at);
    if (had >= 0) {
      if (found[had].score >= score) return;
      found.removeAt(had);
    }
    found.add((url: at, score: score, seconds: seconds, post: post));
  }

  for (final m in _conde.allMatches(text)) {
    return ArticleRecording(url: Uri.parse(m[0]!), seconds: _secondsIn(around(m.start, m.end, 300, 300), m[0]!), fromPage: url);
  }
  for (final m in _eleven.allMatches(text)) {
    String? value(String name) => RegExp('data-$name="([A-Za-z0-9_-]+)"', caseSensitive: false).firstMatch(m[0]!)?[1];
    final (user, project) = (value('publicuserid'), value('projectid'));
    if (user == null || project == null) continue;
    return ArticleRecording(
      url: null,
      ask: Uri.https('api.us.elevenlabs.io', '/v1/audio-native/$user/$project/settings'),
      fromPage: url,
    );
  }
  for (final m in _element.allMatches(text)) {
    // A film's sources are named as a sound's are.
    if (text.lastIndexOf('<audio', m.start) > text.lastIndexOf('<video', m.start)) {
      add(m[1]!, m.start, m.end, played: true);
    } else {
      filmed.add(_web(m[1]!, url));
    }
  }
  for (final m in _file.allMatches(text)) {
    add(m[0]!, m.start, m.end);
  }

  final good = [for (final f in found) if (f.score >= 2) f];
  if (good.isEmpty) {
    // The one sound on the page, and nothing said against it.
    return found.length == 1 && found.single.score == 1
        ? ArticleRecording(url: found.single.url, seconds: found.single.seconds, fromPage: url)
        : null;
  }
  // A list of articles, each with its own.
  if ({for (final f in good) f.post}.length > 1 || good.length > 6) return null;
  int kind(Uri u) => const ['mp3', 'm4a', 'm4b', 'aac', 'ogg', 'oga', 'opus', 'wav'].indexOf(u.path.split('.').last.toLowerCase()) & 15;
  good.sort((a, b) => a.score != b.score ? b.score - a.score : kind(a.url) - kind(b.url));
  final best = good.first;
  return ArticleRecording(url: best.url, seconds: best.seconds, fromPage: url);
}

/// How long the sound at [address] is, by what [said] of it nearest to it.
double? _secondsIn(String said, String address) {
  final at = said.indexOf(address);
  ({double seconds, int far})? best;
  void take(int where, double seconds) {
    if (seconds < 15 || seconds > 12 * 3600) return;
    final far = (where - at).abs();
    if (best == null || far < best!.far) best = (seconds: seconds, far: far);
  }

  for (final m in RegExp(r'"durationInMs"\s*:\s*(\d+)').allMatches(said)) {
    take(m.start, double.parse(m[1]!) / 1000);
  }
  for (final m in RegExp(r'''(?:data-duration(?:hint)?=["']|"duration"\s*:\s*"?)(\d+(?:\.\d+)?)''').allMatches(said)) {
    final n = double.parse(m[1]!);
    take(m.start, n > 60000 ? n / 1000 : n);
  }
  for (final m in RegExp(r'"duration"\s*:\s*"P(?:\d+D)?T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)(?:\.\d+)?S)?"').allMatches(said)) {
    double part(int i) => double.tryParse(m[i] ?? '') ?? 0;
    take(m.start, part(1) * 3600 + part(2) * 60 + part(3));
  }
  return best?.seconds;
}

/// Where the sound is, as the service asked with [ArticleRecording.ask]
/// answers ([json], read); null when it has none ready.
Uri? soundSaidBy(Object? json) {
  if (json is! Map) return null;
  final url = json['audio_url'];
  return url is String && (json['status'] ?? 'ready') == 'ready' ? _web(url, null) : null;
}
