// A site's own recording found in an article's page (article_recording.dart),
// and what else a page plays left alone.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/article_recording.dart';

void main() {
  final page = Uri.parse('https://paper.example/2026/a-long-read');
  ArticleRecording? on(String html, {int? words}) => recordingIn(html, page, words: words);

  test('one a page says is the article read out, from among what else it plays', () {
    final r = on('''
<script>{"props":{"title":"Subscribe to our podcast","src":"https://pod.example/episode/12.mp3"}}</script>
<p>${'What the article says, at some length. ' * 12}</p>
<script>{"audio":{"voice_id":"Ruth","duration":600,"url":"https:\\/\\/cdn.example\\/articles\\/991.mp3?v=2"}}</script>
''', words: 1500)!;
    expect('${r.url}', 'https://cdn.example/articles/991.mp3?v=2');
    expect(r.seconds, 600);
    expect(r.fromPage, page);
  });

  test("the page's only player, its address beside the page's", () {
    expect('${on('<audio controls src="/sound/read.mp3"></audio>')!.url}', 'https://paper.example/sound/read.mp3');
    expect(on('<p>Hear the <a href="https://x.example/alarm.mp3">alarm</a> they mean.</p>'), isNull);
    expect(on('<p>No sound here.</p>'), isNull);
  });

  test("a film's sound is not the article's", () {
    expect(
        on('<video><source src="https://x.example/film.mp4"><source src="https://x.example/film.ogg"></video>'), isNull);
  });

  test('one far too short or too long for the words is another', () {
    const html = '<script>{"narration":{"duration":60,"url":"https://cdn.example/tts/1.mp3"}}</script>';
    expect(on(html, words: 180), isNotNull);
    expect(on(html, words: 4000), isNull);
    expect(on(html), isNotNull, reason: 'words not known');
  });

  test('a list of articles, each with its own, says nothing of this one', () {
    String post(int id) =>
        '{"title":"${'What keeps them apart. ' * 15}","post_id":$id,"tts":"https://cdn.example/tts/$id.mp3"}';
    expect(on('<script>[${post(1)}]</script>'), isNotNull);
    expect(on('<script>[${post(1)},${post(2)}]</script>'), isNull);
  });

  test("a player's service is asked where the sound is", () {
    final r = on('<div id="elevenlabs-audionative-widget" data-publicuserid="u1" data-projectid="p1"></div>')!;
    expect(r.url, isNull);
    expect('${r.ask}', 'https://api.us.elevenlabs.io/v1/audio-native/u1/p1/settings');
    expect('${soundSaidBy({'status': 'ready', 'audio_url': 'https://s.example/a.mp3'})}', 'https://s.example/a.mp3');
    expect(soundSaidBy({'status': 'processing', 'audio_url': 'https://s.example/a.mp3'}), isNull);
    expect(soundSaidBy({'audio_url': 'javascript:1'}), isNull);
    expect(soundSaidBy([]), isNull);
    // One that would have to be made first is not asked for.
    expect(on('<div id="elevenlabs-audionative-widget" data-publicuserid="u1"></div>'), isNull);
  });

  test('it is kept with the article as it was found', () {
    final r = ArticleRecording(url: Uri.parse('https://a.example/1.mp3'), seconds: 61.5, fromPage: page);
    final back = ArticleRecording.fromJson(r.toJson())!;
    expect((back.url, back.ask, back.seconds, back.fromPage), (r.url, null, 61.5, page));
    expect(ArticleRecording.fromJson({'url': 'file:///etc/x.mp3'}), isNull);
    expect(ArticleRecording.fromJson('x'), isNull);
  });
}
