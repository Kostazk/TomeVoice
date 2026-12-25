import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/transcript.dart';
import 'package:tomevoice_spike/video.dart';

import 'video_pages.dart';

void main() {
  const said = [
    'the miller was an old man by then and slept badly',
    'he would walk down to the river before it was light',
    'and listen for the wheel which had not turned in a year',
    'his daughter found him there one morning in the frost',
    'she said nothing and sat down on the wall beside him',
    'and they waited for the sun to come over the hill',
  ];
  final times = [for (var i = 0; i < said.length; i++) i * 9];
  String two(int n) => '$n'.padLeft(2, '0');
  String clock(int at) => '${at ~/ 60}:${two(at % 60)}';

  /// What was found in it, a line each: "#" before a heading.
  List<String>? found(String copied) => transcriptInWords(copied)
      ?.lines
      .map((l) => '${l.heading ? '# ' : ''}${l.at} ${l.text}')
      .toList();
  final plain = [for (final (i, s) in said.indexed) '${times[i]} $s'];

  group('a copied transcript', () {
    test('is known however it is written', () {
      String each(String Function(int i) line) => [for (var i = 0; i < said.length; i++) line(i)].join('\n');
      expect(found(each((i) => '${clock(times[i])}\n${said[i]}')), plain);
      expect(found(each((i) => '${clock(times[i])} ${said[i]}')), plain);
      expect(found(each((i) => '[00:${two(times[i])}] ${said[i]}')), plain);
      expect(found(each((i) => '(0:00:${two(times[i])}) - ${said[i]}')), plain);
      expect(found(each((i) => '- [0:${two(times[i])}](https://youtu.be/abcdefghijk?t=${times[i]}) ${said[i]}')), plain);
      expect(found(each((i) => '${clock(times[i])} – ${clock(times[i] + 9)}: ${said[i]}')), plain);
    });

    test('is known as a file of subtitles', () {
      final srt = [
        for (final (i, s) in said.indexed)
          '${i + 1}\r\n00:00:${two(times[i])},120 --> 00:00:${two(times[i] + 8)},900\r\n<i>${s.substring(0, 20)}\r\n${s.substring(20)}</i>\r\n',
      ].join('\r\n');
      expect(found(srt), [for (final (i, s) in said.indexed) '${times[i]} ${s.substring(0, 20)} ${s.substring(20)}'.replaceAll('  ', ' ')]);
      final vtt = 'WEBVTT\nKind: captions\n\n${[
        for (final (i, s) in said.indexed) '00:${two(times[i])}.000 --> 00:${two(times[i] + 8)}.000 align:start position:0%\n$s\n',
      ].join('\n')}';
      expect(found(vtt), plain);
    });

    test('is a file of subtitles without its notes, and with nothing twice', () {
      final notes = 'WEBVTT\n\nNOTE made by Ada\nfor the mill\n\nSTYLE\n::cue { color: lime }\n\n${[
        for (final (i, s) in said.indexed) '00:${two(times[i])}.000 --> 00:${two(times[i] + 8)}.000\n$s\n',
      ].join('\n')}\nNOTE the end';
      expect(found(notes), plain);
      // As a machine's captions roll: each line comes in below the last.
      final rolling = 'WEBVTT\n\n${[
        for (final (i, s) in said.indexed)
          '00:00:${two(times[i])}.120 --> 00:00:${two(times[i] + 8)}.900 align:start position:0%\n'
              '${i == 0 ? ' ' : said[i - 1]}\n${s.split(' ').first}<00:00:${two(times[i] + 1)}.000><c>${s.substring(s.indexOf(' '))}</c>\n\n'
              '00:00:${two(times[i] + 8)}.900 --> 00:00:${two(times[i] + 8)}.910 align:start position:0%\n$s\n \n',
      ].join('\n')}';
      expect(found(rolling), plain);
      // A person's, who has one say the same again.
      final twice = [
        for (final (i, s) in [...said, 'no', 'no'].indexed)
          '${i + 1}\n00:00:${two(i * 5)},000 --> 00:00:${two(i * 5 + 4)},000\n$s\n',
      ].join('\n');
      expect(found(twice)!.skip(6), ['30 no', '35 no']);
    });

    test("loses YouTube's times in words, run together with what is said", () {
      final copied = [
        'Chapter 1: The mill',
        '0:000 secondsthe miller was old',
        '0:011 second5 of his men had left the mill by then',
        '0:099 secondshe would walk down to the river before it was light',
        'Chapter 2: 2. The river',
        '0:3030 secondsand listen for the wheel which had not turned in a year',
        '1:011 minute, 1 secondhis daughter found him there one morning in the frost',
        '1:101 minute, 10 secondsand they waited for the sun to come over the hill',
      ].join('\n');
      expect(found(copied), [
        '# 0 Chapter 1: The mill',
        '0 the miller was old',
        '1 5 of his men had left the mill by then',
        '9 he would walk down to the river before it was light',
        '# 30 Chapter 2: 2. The river',
        '30 and listen for the wheel which had not turned in a year',
        '61 his daughter found him there one morning in the frost',
        '70 and they waited for the sun to come over the hill',
      ]);
      expect(
        found([for (final (i, s) in said.indexed) '${clock(times[i])}${times[i]} δευτερόλεπτα$s'].join('\n')),
        plain,
      );
      // A language nobody told the app of: what they all begin with.
      expect(found([for (final (i, s) in said.indexed) '${clock(times[i])}${times[i]} sekuntia$s'].join('\n')), plain);
    });

    test('is taken out of the page it was copied with', () {
      final page = [
        'Skip navigation', 'Search', 'The old mill by the river', 'Ada Field', '12K subscribers', 'Transcript', //
        for (final (i, s) in said.indexed) ...[clock(times[i]), s],
        'All', 'From Ada Field', '1:04:15', 'Another long video about the weather in the hills', 'Hill Films', //
        '35:27', 'Why do rivers bend? A short answer to a long question', '401 views',
      ].join('\n');
      expect(found(page), plain);
      final t = transcriptInWords(page)!;
      expect((t.title, t.left > 20), (null, true));
      final alone = transcriptInWords('The old mill by the river\n\n${[for (final (i, s) in said.indexed) '${clock(times[i])} $s'].join('\n')}')!;
      expect((alone.title, alone.left), ('The old mill by the river', 0));
    });

    test('is not seen where there is none', () {
      for (final other in [
        // The parts of a video, an evening, a day, a chapter's verses, a page.
        '0:00 Intro\n1:40 The river\n6:15 The mill\n12:02 The frost\n19:30 The wall\n24:10 Credits',
        [for (var h = 1; h < 8; h++) '$h:00 pm ${said[h % 6]}'].join('\n'),
        [for (var h = 9; h < 18; h++) '$h:30 ${said[h % 6]}, ${said[(h + 1) % 6]}'].join('\n'),
        [for (var v = 10; v < 32; v++) '1:$v ${said[v % 6]} ${said[(v + 1) % 6]}'].join('\n'),
        [for (var i = 0; i < 12; i++) '${clock(i * 25)} a part of it, called number $i, and what is in it'].join('\n'),
        '${said.join('. ')}. At 0:45 he stood up.\nAt 1:10 he sat down.',
        said.join('\n'),
        '',
      ]) {
        expect(found(other), isNull, reason: other.split('\n').first);
      }
    });
  });

  group('when it was said', () {
    final html = transcriptHtml([
      (at: 0, text: 'Chapter 1: The mill', heading: true),
      for (final (i, s) in said.indexed) (at: times[i], text: s, heading: false),
      (at: 60, text: 'Chapter 2: The river & after', heading: true),
      (at: 3600, text: 'He would walk down. Yes. The miller was an old man', heading: false),
      (at: 3605, text: 'by then, she said.', heading: false),
    ]);

    test('is kept for each word, and shown nowhere', () {
      expect(html, startsWith('<h2 data-at="0:0">The mill</h2>\n<p data-at="0:0 11:9 22:18 '));
      expect(wordsOfTranscript(html), startsWith('The mill\n\nthe miller was an old man by then'));
      expect(wordsOfTranscript(html), contains('\n\nThe river & after\n\nHe would'));
    });

    test('is found by its words', () {
      final when = SaidTimes.of('<html><body><p>Watch on YouTube</p>$html</body></html>')!.when;
      expect(when('His daughter found him there, one morning'), 27);
      expect(when('which had not turned'), 18);
      expect(when('The river & after He would walk'), 3600);
      expect(when('by then, she said.', through: 0.9), 3605);
      // Said twice: the nearer.
      expect(when('the miller was an old man by then'), 0);
      expect(when('The miller was an old man by then', through: 0.95), 3600);
      expect(when('Watch on YouTube'), isNull);
      expect(when('…'), isNull);
      expect(SaidTimes.of('<html><body><p>And now the mill.</p></body></html>'), isNull);
    });

    test('is where its video is opened', () {
      final video = youtubeAddress('abcdefghijk');
      expect('${videoFrom(video, 860)}', 'https://www.youtube.com/watch?v=abcdefghijk&t=860s');
      expect(videoFrom(video, 0), video);
      expect(videoFrom(Uri.parse('https://talks.example/mills'), 5), isNull);
      expect([clockTime(5), clockTime(860), clockTime(41540)], ['0:05', '14:20', '11:32:20']);
    });
  });

  test('of a page whose video has a file of captions', () {
    final file = 'WEBVTT\n\nNOTE Made up\n\n'
        '${[for (var i = 0; i < 9; i++) '${i + 1}\n00:00:0$i.000 --> 00:00:0$i.900\n<v Ada>Part $i & its mill.\n'].join('\n')}';
    final lines = wordsOnPage(captionsPage(file));
    expect(lines.first, (at: 0, text: 'Part 0 & its mill.', heading: false));
    expect((lines.length, lines.last.at), (9, 8));
    expect(wordsOnPage(transcriptPage([('0:00', 'And now the mill.')])).single.text, 'And now the mill.');
    expect(wordsOnPage('<html><body><p>0:00 An article.</p></body></html>'), isEmpty);
  });
}
