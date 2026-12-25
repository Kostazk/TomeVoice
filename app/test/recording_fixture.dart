// A made-up article and a made-up reading of it, for the tests: each word
// of the reading carries its own number in its sound, so a stand-in for the
// listener hears just what was said, and when.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:tomevoice_spike/speech_ear.dart';

const _parts = ['ba', 'ke', 'li', 'mo', 'nu', 'pra', 'sti', 'ver', 'gol', 'den', 'fa', 'rish', 'tom', 'wel', 'yan', 'cu'];
const _others = ['zeh', 'jop', 'xi', 'quo', 'haz', 'sju', 'wov', 'ghe', 'zzi', 'phox'];

/// [n] sentences of words that are nobody's, the same each time; [other]:
/// of quite another sound.
List<String> madeSentences(int n, {int seed = 7, bool other = false}) {
  final r = math.Random(seed);
  final parts = other ? _others : _parts;
  String word() => [for (var i = 0, k = 2 + r.nextInt(2); i < k; i++) parts[r.nextInt(parts.length)]].join();
  return [
    for (var i = 0; i < n; i++)
      () {
        final s = [for (var w = 0; w < 7 + r.nextInt(6); w++) word()].join(' ');
        return '${s[0].toUpperCase()}${s.substring(1)}.';
      }(),
  ];
}

/// [sentences] read out, but for those [leftOut], after [before].
class MadeReading {
  MadeReading(List<String> sentences, {Set<int> leftOut = const {}, String before = ''}) {
    var at = .5;
    void say(String s) {
      for (final w in s.split(' ')) {
        words.add((text: w, start: at, end: at + .3));
        at += .35;
      }
      at += .55;
    }

    if (before.isNotEmpty) say(before);
    for (var i = 0; i < sentences.length; i++) {
      starts.add(leftOut.contains(i) ? null : at);
      if (!leftOut.contains(i)) say(sentences[i]);
    }
    seconds = at + .5;
    pcm = Int16List((seconds * earRate).ceil());
    for (var k = 0; k < words.length; k++) {
      final from = (words[k].start * earRate).round();
      for (var i = 0; i < .3 * earRate; i++) {
        pcm[from + i] = i % 40 < 20 ? 4000 : -4000;
      }
      pcm
        ..[from] = _mark
        ..[from + 1] = k + 1
        ..[from + 2] = _mark;
    }
  }

  static const _mark = 31000;

  final words = <HeardWord>[];

  /// When each sentence begins; null for one left out.
  final starts = <double?>[];
  late final double seconds;

  /// At [earRate].
  late final Int16List pcm;

  /// How far out the guess at its length is, as it comes.
  double guess = 1.02;

  /// Every stretch asked for, in seconds.
  final asked = <(double, double)>[];

  Future<Float32List> sound(double from, double to) async {
    asked.add((from, to));
    final a = (from * earRate).round(), b = math.min((to * earRate).round(), pcm.length);
    return Float32List.fromList([for (var i = a; i < b; i++) pcm[i] / 32768]);
  }

  /// As the phone's decoder gives a file's sound (narration.dart): of the
  /// first [length] bytes of a [whole], what is in them, and a guess, a
  /// little out, at how long all of it is.
  Future<({Uint8List pcm, int channels, int sampleRate, int firstUs, int durationUs})> decode({
    required String path,
    required int offset,
    required int length,
    required int beginUs,
    required int endUs,
    int? whole,
  }) async {
    asked.add((beginUs / 1e6, endUs / 1e6));
    final here = whole == null ? pcm.length : pcm.length * length ~/ whole;
    final first = math.max(0, ((beginUs - 200000) * earRate / 1e6).floor());
    final last = math.min(here, ((endUs + 100000) * earRate / 1e6).ceil());
    return (
      pcm: Int16List.fromList(pcm.sublist(math.min(first, last), last)).buffer.asUint8List(),
      channels: 1,
      sampleRate: earRate,
      firstUs: (first * 1e6 / earRate).round(),
      durationUs: (seconds * (whole == null ? 1e6 : guess * 1e6)).round(),
    );
  }

  List<HeardWord> Function(Float32List pcm) get ear => _earOf([for (final w in words) w.text]);
}

/// Hears [said]; it takes only them to the isolate it hears on.
List<HeardWord> Function(Float32List pcm) _earOf(List<String> said) => (pcm) {
      final out = <HeardWord>[];
      for (var i = 0; i + 2 < pcm.length; i++) {
        if (pcm[i] < .94 || pcm[i + 2] < .94) continue;
        final k = (pcm[i + 1] * 32768).round() - 1;
        if (k >= 0 && k < said.length) out.add((text: said[k], start: i / earRate, end: i / earRate + .3));
      }
      return out;
    };
