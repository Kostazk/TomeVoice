import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/punctuation.dart';
import 'package:tomevoice_spike/video.dart';

void main() {
  VideoLine line(int at, String text) => (at: at, text: text, heading: false);
  List<String> texts(List<VideoLine> lines) => [for (final l in lines) l.text];

  group('full stops', () {
    final spoken = [for (var i = 0; i < 12; i++) line(i * 5, 'he said that the mill was old and it was cold')];

    test('are wanted by English without them, and by nothing else', () {
      expect(wantsPunctuation(spoken), isTrue);
      expect(wantsPunctuation([for (final l in spoken) line(l.at, '${l.text}.')]), isFalse);
      expect(wantsPunctuation(spoken.take(2).toList()), isFalse, reason: 'too little to tell');
      expect(wantsPunctuation([for (final l in spoken) line(l.at, 'είπε πως ο μύλος ήταν παλιός και έκανε κρύο')]), isFalse);
      expect(wantsPunctuation([for (final l in spoken) line(l.at, 'diceva che il mulino era vecchio e faceva freddo')]), isFalse);
      expect(wantsPunctuation(const []), isFalse);
    });

    test('go in the lines as they were, with the capitals after them', () {
      final asked = <String>[];
      final got = withPunctuation([
        (at: 0, text: 'Chapter 1: the mill', heading: true),
        line(0, '[Music] foreign and thank you'),
        line(4, "very much i'm told the bbc came >> did Ada"),
        line(9, 'see it. on the 15th um yes'),
        (at: 15, text: 'Chapter 2: the river', heading: true),
        line(15, 'and so it went'),
      ], (words) {
        asked.add(words);
        return words.startsWith('foreign')
            ? "Foreign, and thank you very much. I'M told the BBC came. did ada see it, on The 15TH UM. Yes?"
            : 'and so it went.';
      });
      expect(asked, ["foreign and thank you very much i'm told the bbc came did ada see it on the 15th um yes", 'and so it went']);
      expect(texts(got), [
        'Chapter 1: the mill',
        '[Music] Foreign, and thank you',
        "very much. I'm told the BBC came. >> Did Ada",
        'see it. On The 15th Um. Yes?',
        'Chapter 2: the river',
        'And so it went.',
      ]);
      expect([for (final l in got) l.at], [0, 0, 4, 9, 15, 15]);
    });

    test('never change the words, whatever comes back', () {
      final lines = [line(0, 'the mill was old'), line(3, 'and i was cold')];
      expect(texts(withPunctuation(lines, (_) => 'The mill is old. And I was cold.')), ['The mill was old.', 'And I was cold.']);
      expect(texts(withPunctuation(lines, (_) => 'Something else')), ['The mill was old', 'and I was cold']);
      expect(texts(withPunctuation(lines, (_) => '')), ['The mill was old', 'and I was cold']);
    });

    test('are asked for a little at a time, each word where it has others round it', () {
      final long = [for (var i = 0; i < 40; i++) line(i, 'one two three four five six word$i')];
      final most = <int>[];
      final got = withPunctuation(long, (words) {
        final all = words.split(' ');
        most.add(all.length);
        expect(words.length, lessThanOrEqualTo(420));
        // Wrong at both ends of what it is given, as such a model is.
        return [
          for (final (i, w) in all.indexed)
            i < 5 && most.length > 1 || i > all.length - 6 && !words.endsWith('word39') ? '$w?' : (w.startsWith('word') ? '$w.' : w),
        ].join(' ');
      });
      expect(most.length, greaterThan(3));
      expect(texts(got), [for (var i = 0; i < 40; i++) 'One two three four five six word$i.']);
    });
  });
}
