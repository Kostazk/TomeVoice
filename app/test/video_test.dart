// A video as something saved: which addresses lead to one, what its page says
// of it, and its transcript made into paragraphs. The pages are made up, in
// the shape YouTube's have.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/article.dart';
import 'package:tomevoice_spike/video.dart';

import 'video_pages.dart';

void main() {
  test('the addresses that lead to a video on YouTube', () {
    for (final a in [
      'https://www.youtube.com/watch?v=abcdefghijk',
      'https://m.youtube.com/watch?v=abcdefghijk&t=62s',
      'https://www.youtube.com/watch?app=desktop&v=abcdefghijk',
      'https://youtu.be/abcdefghijk?si=xyz',
      'https://youtube.com/shorts/abcdefghijk',
      'https://www.youtube.com/live/abcdefghijk?feature=share',
    ]) {
      expect(youtubeVideoOf(Uri.parse(a)), 'abcdefghijk', reason: a);
    }
    for (final a in [
      'https://www.youtube.com/@ada',
      'https://www.youtube.com/playlist?list=PLabcdefghijk',
      'https://www.youtube.com/watch?v=short',
      'https://vimeo.com/76979871',
      'https://notyoutube.com/watch?v=abcdefghijk',
      'https://site.test/?u=https://youtu.be/abcdefghijk',
    ]) {
      expect(youtubeVideoOf(Uri.parse(a)), isNull, reason: a);
    }
  });

  test('how long a video is, in words', () {
    expect([for (final s in [0, 45, 90, 1805, 3600, 3900]) videoLength(s)], ['', '45 s', '2 min', '30 min', '1h', '1h 5m']);
  });

  group('the page of a video of another site', () {
    final url = Uri.parse('https://talks.test/mills');

    test('has what is said in it, when it is written out there', () {
      final said = [for (var i = 0; i < 60; i++) 'The mill of day $i turned slowly, and nobody minded. (Laughter)'].join(' ');
      final v = videoPage(talkPage(said: said), url: url)!;
      final a = videoArticle(v);
      expect((a.video!.words, v.seconds), (true, 600));
      expect(a.text, allOf(contains('The mill of day 59 turned slowly'), isNot(contains('Laughter')), isNot(contains('A talk of ten'))));
      expect(a.about, allOf(contains('A video of 10 min on Talks.'), contains('What is said in it is its text')));
      final paragraphs = [for (final m in RegExp(r'<p>(.*?)</p>', dotAll: true).allMatches(a.html)) m[1]!];
      expect(paragraphs.length, greaterThan(5));
      expect(paragraphs.every((p) => p.split(' ').length < 90), isTrue);
      expect(a.html, isNot(contains('data-at')), reason: 'nobody says when');
    });

    test('is not taken at its word for less than anyone says in that time', () {
      final v = videoPage(talkPage(said: 'A few words of what is said. ' * 10, seconds: 1800), url: url)!;
      expect(v.said, isNull);
    });

    test('may show it, which only looking tells', () {
      final a = videoArticle(videoPage(talkPage(), url: url)!);
      expect((a.video!.words, a.video!.wordsAt), (false, url));
      expect(a.about, allOf(contains('Get its words'), contains('if the page shows a transcript')));
    });
  });

  group('the page of a video', () {
    test('says what it is', () {
      final v = readYoutube(
        youtubePage(
          title: 'The mill "by" the {river}',
          about: 'A walk.\n\nMore at https://example.org/mill.\n----',
          captions: [
            {'baseUrl': '/api/timedtext', 'languageCode': 'en', 'kind': 'asr'},
          ],
        ),
        'abcdefghijk',
      )!;
      expect(v.title, 'The mill "by" the {river}');
      expect(v.maker, 'Ada Field');
      expect(v.seconds, 1805);
      expect(v.published, (year: 2025, month: 10, day: 22));
      expect(v.captions, Captions.machine);
      expect(v.language, 'en');
      expect(v.pictures.first.path, endsWith('/large.jpg'));

      final a = videoArticle(v);
      expect('${a.url}', 'https://www.youtube.com/watch?v=abcdefghijk');
      expect(a.site, 'YouTube');
      expect(a.byline, 'Ada Field');
      expect(a.suspicious, isFalse, reason: 'few words are all there is');
      expect(a.html, contains('<p>More at <a href="https://example.org/mill">example.org/mill</a>.</p>'));
      expect(a.html, isNot(contains('----')));
      expect(a.html, contains('data-href="https://www.youtube.com/watch?v=abcdefghijk"'));
      expect(a.about, allOf(contains('A video of 30 min on YouTube.'), contains('Get its words'), contains('expect slips')));
      expect(a.video!.words, isFalse);
      expect('${a.video!.wordsAt}', 'https://www.youtube.com/watch?app=desktop&v=abcdefghijk&hl=en&persist_hl=1',
          reason: 'in the language it is spoken in, or its words come translated');
      expect(SavedVideo.fromJson(a.video!.toJson())!.wordsAt, a.video!.wordsAt);
      expect('${SavedVideo(url: v.url, captions: true).wordsAt}', 'https://www.youtube.com/watch?app=desktop&v=abcdefghijk');
    });

    test('says when it has no captions, and then offers no words', () {
      final a = videoArticle(readYoutube(youtubePage(), 'abcdefghijk')!);
      expect(a.about, contains('It has no captions'));
      expect(a.video!.wordsAt, isNull);
      final written = readYoutube(
          youtubePage(captions: [
            {'languageCode': 'el'},
            {'languageCode': 'en', 'kind': 'asr'},
          ]),
          'abcdefghijk')!;
      expect(written.captions, Captions.written);
      expect(written.language, 'en', reason: 'what is heard in it');
    });

    test('is in the language it was made in, whatever YouTube has dubbed it into', () {
      const heard = [
        {'languageCode': 'en', 'kind': 'asr'},
        {'languageCode': 'it', 'kind': 'asr'},
      ];
      String? language(List<String> sounds) => readYoutube(youtubePage(captions: heard, sounds: sounds), 'abcdefghijk')!.language;
      expect(language(['en-US.10', 'it.4']), 'it');
      expect(language(['en-US.4', 'it.10']), 'en');
      // Not said which: the one it plays first.
      expect(language(['it.10', 'en-US.10']), 'it');
      expect(language([]), 'en');
    });

    test('says when it is gone; and nothing when only the asking is refused', () {
      expect(
        () => readYoutube(
            youtubePage(instead: {
              'playabilityStatus': {'status': 'ERROR', 'reason': 'This video is unavailable'},
            }),
            'abcdefghijk'),
        throwsA(isA<ArticleProblem>().having((e) => e.message, 'message', contains('This video is unavailable'))),
      );
      expect(
          readYoutube(
              youtubePage(instead: {
                'playabilityStatus': {'status': 'LOGIN_REQUIRED'},
              }),
              'abcdefghijk'),
          isNull);
      expect(readYoutube('<html><body>Before you continue</body></html>', 'abcdefghijk'), isNull);
      expect(readYoutube('<script>var ytInitialPlayerResponse = {"videoDetails": {"title": "Cut', 'abcdefghijk'), isNull);
    });

    test('of any other site, by what its head says', () {
      const page = '<html lang="en"><head><title>On mills | Talks</title><meta property="og:type" content="video.other"/>'
          '<meta property="og:site_name" content="Talks"/><meta property="og:title" content="On mills"/>'
          '<meta property="og:image" content="/still.jpg"/>'
          '<script type="application/ld+json">{"@type":"VideoObject","name":"On mills","description":"A talk &amp; a walk.",'
          '"duration":"PT1H2M5S","uploadDate":"2024-05-06T10:00:00Z","author":{"@type":"Person","name":"Ada Field"}}</script>'
          '</head><body><p>Watch</p></body></html>';
      final v = videoPage(page, url: Uri.parse('https://talks.example/mills'))!;
      expect((v.title, v.maker, v.site, v.seconds), ('On mills', 'Ada Field', 'Talks', 3725));
      expect('${v.pictures.single}', 'https://talks.example/still.jpg');
      expect(v.about, 'A talk & a walk.');

      const quiet = '<html><head><meta property="og:type" content="video"/><meta property="og:title" content="On mills"/>'
          '<link rel="alternate" type="application/json+oembed" href="/card?id=1"/></head><body></body></html>';
      final short = videoPage(quiet, url: Uri.parse('https://talks.example/mills'))!;
      expect('${short.card}', 'https://talks.example/card?id=1');
      final full = short.carded({'title': 'Other', 'author_name': 'Ada Field', 'duration': 62, 'thumbnail_url': 'https://talks.example/s.jpg'});
      expect((full.title, full.maker, full.seconds, full.pictures.length), ('On mills', 'Ada Field', 62, 1));

      expect(videoPage('<html><head><meta property="og:type" content="article"/></head><body></body></html>',
          url: Uri.parse('https://talks.example/mills')), isNull);
    });
  });

  group('a transcript', () {
    List<String> paragraphs(List<(String, String)> lines) => [
          for (final m in RegExp(r'<(p|h2) data-at="[\d: ]+">(.*?)</\1>').allMatches(transcriptHtml(transcriptIn(transcriptPage(lines)))))
            m[1] == 'h2' ? '# ${m[2]}' : m[2]!,
        ];

    test('is read on as one, without what is said of the sound', () {
      expect(
        paragraphs([
          ('', 'Chapter 1: The mill'),
          ('0:00', 'Translator: Ada Field Reviewer: Ben Hill'),
          ('0:00', 'And now the mill. The miller was old and nearly at'),
          ('0:08', 'the end of his work when he & his son'),
          ('0:15', 'left it.'),
          ('0:20', '[Music]'),
          ('1:00', 'Once it was a banquet.'),
          ('', 'Κεφάλαιο 2: 2. After'),
          ('1:11', '♪ La la ♪'),
          ('1:17', 'I fled. >> Did you?'),
        ]),
        [
          '# The mill',
          'And now the mill. The miller was old and nearly at the end of his work when he &amp; his son left it.',
          'Once it was a banquet.',
          '# 2. After',
          'La la I fled.',
          'Did you?',
        ],
      );
    });

    test('ends its paragraphs with sentences, and somewhere when it has none', () {
      final long = paragraphs([
        for (var i = 0; i < 40; i++) ('${i ~/ 12}:${'${i * 5 % 60}'.padLeft(2, '0')}', 'she walked down to the harbour and watched the boats${i % 3 == 2 ? '.' : ''}'),
      ]);
      expect(long.length, greaterThan(3));
      expect(long.take(long.length - 1).every((p) => p.endsWith('.')), isTrue);
      final bare = paragraphs([
        for (var i = 0; i < 40; i++) ('${i ~/ 12}:${'${i * 5 % 60}'.padLeft(2, '0')}', 'she walked down to the harbour and watched the boats'),
      ]);
      expect(bare.length, 3);
    });

    test('is found only on the page made for it', () {
      expect(transcriptIn('<html><body><p data-at="0:00">Not this</p></body></html>'), isEmpty);
      final a = videoArticle(readYoutube(youtubePage(about: 'A walk.'), 'abcdefghijk')!,
          said: transcriptIn(transcriptPage([('0:00', 'And now the mill.')])));
      expect(a.html, allOf(contains('<p data-at="0:0">And now the mill.</p>'), isNot(contains('A walk.'))));
      expect(a.video!.words, isTrue);
      expect(a.about, contains('for your voice to read'));
      // Only music: nothing is said in it.
      expect(videoArticle(readYoutube(youtubePage(), 'abcdefghijk')!, said: transcriptIn(transcriptPage([('0:00', '[Music]')])))
          .video!.words, isFalse);
    });
  });

  test('what is kept of a video', () {
    final v = SavedVideo(url: youtubeAddress('abcdefghijk'), seconds: 62, words: true, captions: true, begun: true);
    expect(SavedVideo.fromJson(v.toJson())!.toJson(), v.toJson());
    expect(SavedVideo.fromJson({'url': 'javascript:1'}), isNull);
    expect(SavedVideo.fromJson('x'), isNull);
  });
}
