import 'dart:math' as math;
import 'dart:typed_data';

/// The sound of something read to its end: three quiet notes of an A major
/// chord, coming to rest on it (E, A, C sharp), struck softly and left to
/// ring. Made here, as 16-bit mono at [finishSoundRate], and made once.
final Uint8List finishSound = _make();
const finishSoundRate = 44100;

const _seconds = 2.6;

/// How loud its loudest moment is: well under the voice it follows.
const _peak = 0.2;

/// Each note: when it is struck, its pitch and how strongly.
const _notes = [(0.0, 329.63, 0.8), (0.17, 440.0, 1.0), (0.36, 554.37, 0.62)];

/// What rings in a note: a multiple of its pitch, how strongly, and in how
/// many seconds it falls to a third. The higher ones go first, as in a
/// felted piano's.
const _rings = [(1.0, 1.0, 0.62), (2.0, 0.2, 0.3), (3.0, 0.07, 0.16), (5.4, 0.018, 0.05)];

Uint8List _make() {
  final n = (finishSoundRate * _seconds).round();
  final mix = Float64List(n);
  // Struck with felt, not a hammer: no click.
  final attack = (finishSoundRate * 0.014).round();
  for (final (at, pitch, force) in _notes) {
    final from = (at * finishSoundRate).round();
    for (final (times, strength, fall) in _rings) {
      // A ringing resonator: each sample from the two before it.
      final w = 2 * math.pi * pitch * times / finishSoundRate;
      final r = math.exp(-1 / (fall * finishSoundRate));
      final a = 2 * r * math.cos(w), b = r * r;
      var before = 0.0, now = r * math.sin(w) * force * strength;
      for (var i = from + 1; i < n; i++) {
        final since = i - from;
        mix[i] += since < attack ? now * (0.5 - 0.5 * math.cos(math.pi * since / attack)) : now;
        final next = a * now - b * before;
        before = now;
        now = next;
      }
    }
  }
  var loudest = 0.0;
  for (final v in mix) {
    loudest = math.max(loudest, v.abs());
  }
  // The last of it let go, not cut.
  final close = (finishSoundRate * 0.4).round();
  final out = Int16List(n);
  for (var i = 0; i < n; i++) {
    final left = n - 1 - i;
    out[i] = (mix[i] / loudest * _peak * (left < close ? left / close : 1) * 32767).round();
  }
  return out.buffer.asUint8List();
}
