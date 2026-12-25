import 'dart:convert';

/// A made-up page of YouTube about a video, in the shape YouTube's own has.
String youtubePage({
  String title = 'The mill by the river',
  String maker = 'Ada Field',
  int seconds = 1805,
  String about = '',
  List<Map<String, Object?>> captions = const [],
  List<String> sounds = const [],
  Map<String, Object?>? instead,
}) {
  final said = instead ??
      {
        'playabilityStatus': {'status': 'OK'},
        'videoDetails': {
          'videoId': 'abcdefghijk',
          'title': title,
          'lengthSeconds': '$seconds',
          'shortDescription': about,
          'author': maker,
          'thumbnail': {
            'thumbnails': [
              {'url': 'https://i.ytimg.com/vi/abcdefghijk/small.jpg', 'width': 120, 'height': 90},
              {'url': 'https://i.ytimg.com/vi/abcdefghijk/large.jpg', 'width': 1280, 'height': 720},
            ],
          },
        },
        'microformat': {
          'playerMicroformatRenderer': {'publishDate': '2025-10-22T16:00:12-07:00'},
        },
        if (captions.isNotEmpty)
          'captions': {
            'playerCaptionsTracklistRenderer': {
              'captionTracks': captions,
              'audioTracks': [
                for (final id in sounds) {'audioTrackId': id},
              ],
              'defaultAudioTrackIndex': 0,
            },
          },
      };
  return '<html lang="el"><head><title>$title - YouTube</title>'
      '<script>if (window["ytInitialPlayerResponse"]) {}</script>'
      '<script nonce="x">var ytInitialPlayerResponse = ${jsonEncode(said)};var meta = {"a": "}"};</script></head>'
      '<body><p>Skip navigation</p></body></html>';
}

/// What the app's browser makes of a transcript that YouTube shows.
String transcriptPage(List<(String at, String text)> lines) =>
    '<html><head><title>The mill by the river - YouTube</title></head><body><article data-tv-transcript="">'
    '${[
      for (final (at, text) in lines)
        at.isEmpty ? '<h2 data-at="">$text</h2>' : '<p data-at="$at">${const HtmlEscape(HtmlEscapeMode.element).convert(text)}</p>',
    ].join()}'
    '</article></body></html>';

/// A made-up page of another site about a talk: with [said], all that is said
/// in it, as some give it to search engines.
String talkPage({String? said, int seconds = 600}) => '<html lang="en"><head><title>On mills</title>'
    '<meta property="og:type" content="video.other"/><meta property="og:title" content="On mills"/>'
    '<meta property="og:site_name" content="Talks"/><meta property="og:description" content="A talk of ten minutes."/>'
    '<script type="application/ld+json">${jsonEncode({
          '@context': 'https://schema.org',
          '@type': 'VideoObject',
          'name': 'On mills',
          'duration': 'PT${seconds}S',
          if (said != null) 'transcript': said,
        })}</script></head><body><p>Watch</p></body></html>';

/// What the app's browser makes of the file of captions a page's video has.
String captionsPage(String file) => '<html><head><title>On mills</title></head><body><pre data-tv-captions="">'
    '${const HtmlEscape(HtmlEscapeMode.element).convert(file)}</pre></body></html>';
