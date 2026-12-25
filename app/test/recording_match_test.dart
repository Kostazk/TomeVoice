// An article's words laid over a recording of it (recording_match.dart):
// where each sentence begins, what the recording leaves out or says beside
// the text, where the reader is first, and a recording of something else.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/recording_match.dart';

import 'recording_fixture.dart';

void main() {
  RecordingMatch matchOf(List<String> sentences, MadeReading read, {Heard? heard}) => RecordingMatch(
        text: SpokenText(sentences),
        heard: heard ?? Heard(read.seconds),
        sound: read.sound,
        hear: read.ear,
      );

  void expectPlaced(Following f, MadeReading read) {
    for (var i = 0; i < read.starts.length; i++) {
      final at = read.starts[i], got = f.stretches[i];
      if (at == null) {
        expect(got, isNull, reason: 'sentence $i is not read out');
      } else if (i > 0) {
        expect(got, isNotNull, reason: 'sentence $i was not found');
        // Never after its first word, nor before the last of the one before.
        expect(got!.from / 1000, inInclusiveRange(at - .6, at + .02), reason: 'sentence $i');
      }
    }
  }

  test('each sentence is found where it is said, with its words', () async {
    final sentences = madeSentences(60);
    final read = MadeReading(sentences);
    final m = matchOf(sentences, read);
    while (await m.step()) {}
    final f = m.following;
    expect((f.follows, f.all), (true, true));
    expect(f.found, greaterThan(.95));
    expect(f.known, everyElement(isTrue));
    expectPlaced(f, read);
    // One ends where the next begins: nothing of the recording is lost.
    for (var i = 0; i + 1 < sentences.length; i++) {
      expect(f.stretches[i]!.to, f.stretches[i + 1]!.from);
    }
    final words = f.words[20]!;
    expect(words.length, sentences[20].split(' ').length * 3);
    expect(sentences[20].substring(words[3], words[4]), sentences[20].split(' ')[1]);
    expect(words[5] / 1000, closeTo(read.starts[20]! + .35, .25));
  });

  test('what it leaves out is passed over', () async {
    final sentences = madeSentences(50);
    final read = MadeReading(sentences, leftOut: {12, 13, 30}, before: madeSentences(1, other: true).single);
    final m = matchOf(sentences, read);
    while (await m.step()) {}
    expectPlaced(m.following, read);
    expect(m.following.stretches[0]!.from / 1000, closeTo(read.starts[0]!, .6), reason: 'after what it says first');
    expect(m.following.known[12], isTrue);
  });

  test('what it says before the text is heard with a title it does not read', () async {
    final sentences = madeSentences(40);
    final read = MadeReading(sentences, leftOut: {0}, before: madeSentences(1, other: true).single);
    final m = matchOf(sentences, read);
    while (await m.step()) {}
    expect(m.following.stretches[0], (from: 0, to: m.following.stretches[1]!.from));
    expect(m.following.stretches[1]!.from / 1000, closeTo(read.starts[1]!, .6));
  });

  test('it listens first where the reader is', () async {
    final sentences = madeSentences(150);
    final read = MadeReading(sentences);
    final m = matchOf(sentences, read)..wanted = 90;
    var turns = 0;
    while (!m.following.known[90]) {
      await m.step();
      turns++;
    }
    expect(turns, lessThan(5), reason: 'of ${m.heard.turns.length}');
    expect(m.following.all, isFalse);
    expect(m.following.stretches[90]!.from / 1000, closeTo(read.starts[90]!, .6));
  });

  test('the sentence waited for is told of first, and keeps the end it was given', () async {
    final sentences = madeSentences(60);
    final read = MadeReading(sentences);
    var hearings = 0;
    // At first it gives up in the middle of a stretch, as the listener does at times.
    final m = RecordingMatch(
      text: SpokenText(sentences),
      heard: Heard(read.seconds),
      sound: read.sound,
      hear: (pcm) => [
        for (final w in read.ear(pcm))
          if (hearings > 0 || w.start < 8 || w.start > 14) w,
      ],
    );
    final early = <Following>[];
    int? heardBy;
    while (await m.step(early: (now) {
      heardBy ??= hearings;
      early.add(now);
      hearings++;
    })) {}
    expect(early, hasLength(1));
    expect(heardBy, 0, reason: 'before anything is listened to again');
    final first = early.single;
    expect((first.all, first.known.where((k) => k).length, first.known[0]), (false, 1, true));
    final now = m.following;
    expect(now.stretches[0]!.to, first.stretches[0]!.to);
    // What follows it goes on where it ended.
    final next = now.stretches.skip(1).firstWhere((s) => s != null)!;
    expect(next.from, first.stretches[0]!.to);
    expect(now.all, isTrue);
  });

  test('the sentence waited for is told of as soon as a second listening makes it out', () async {
    final sentences = madeSentences(60);
    final read = MadeReading(sentences);
    var hearings = 0;
    int? toldAfter;
    // Next to nothing of the opening is made out at first, as under music.
    final m = RecordingMatch(
      text: SpokenText(sentences),
      heard: Heard(read.seconds),
      sound: read.sound,
      hear: (pcm) {
        final all = read.ear(pcm);
        return hearings++ == 0 ? [for (final w in all) if (w.start > 12 && w.start < 13) w] : all;
      },
    );
    Following? first;
    await m.step(early: (now) {
      first = now;
      toldAfter = hearings;
    });
    expect(toldAfter, 2);
    expect(hearings, greaterThanOrEqualTo(2));
    expect(first!.known[0], isTrue);
    expect(m.following.stretches[0]!.to, first!.stretches[0]!.to);
    expect(first!.stretches[0]!.to / 1000, closeTo(read.starts[1]!, .6));
  });

  test('what was heard is kept: nothing is listened to again, another cut of the text among it', () async {
    final sentences = madeSentences(40);
    final read = MadeReading(sentences);
    final m = matchOf(sentences, read);
    while (await m.step()) {}
    read.asked.clear();
    final kept = Heard.fromJson(jsonDecode(jsonEncode(m.heard.toJson())), read.seconds)!;
    final again = matchOf(sentences, read, heard: kept);
    expect(again.done, isTrue);
    expect(again.following.stretches, m.following.stretches);
    final joined = ['${sentences[0]} ${sentences[1]}', ...sentences.skip(2)];
    expect(matchOf(joined, read, heard: kept).following.stretches[1], m.following.stretches[2]);
    expect(read.asked, isEmpty);
    expect(Heard.fromJson(jsonDecode(jsonEncode(m.heard.toJson())), read.seconds + 60), isNull,
        reason: 'another recording');
  });

  test("a recording of something else plays, spread over the text", () async {
    final sentences = madeSentences(120);
    final read = MadeReading(madeSentences(120, other: true));
    final m = matchOf(sentences, read);
    var turns = 0;
    while (await m.step()) {
      turns++;
    }
    expect(turns, lessThan(m.heard.turns.length), reason: 'given up on early');
    final f = m.following;
    expect(f.follows, isFalse);
    expect(f.known, everyElement(isTrue));
    expect(f.stretches.first!.from, 0);
    expect(f.stretches.last!.to / 1000, closeTo(read.seconds, .1));
  });

  test('letters sound alike without their accents, in Greek by their sound', () {
    expect(soundOf('Café, déjà-vu!'), 'cafedejavu');
    expect(soundOf('Οι άνθρωποι'), soundOf('ι ανθροπι'));
    expect(soundOf('…'), '');
  });
}
