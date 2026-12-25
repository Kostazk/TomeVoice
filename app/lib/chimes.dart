import 'dart:math' as math;
import 'dart:typed_data';

/// The app's two sounds, made here as 16-bit mono at [chimeRate], each once:
/// notes struck softly and left to ring.
const chimeRate = 44100;

/// The sound as reading begins, over the wait for the voice: A, E and B, a
/// chord that is left open. It rings on for as long as a voice can take, and
/// fades when the voice comes (SpeechService.hush).
final Uint8List startSound = _make(
  const [(0.0, 220.0, 0.62), (0.16, 329.63, 1.0), (0.4, 493.88, 0.5)],
  seconds: 4.2,
  peak: 0.16,
  ring: 1.7,
);

/// How long its notes take to be struck and heard: a voice that was ready
/// before it waits for them.
const startSoundLead = Duration(milliseconds: 650);

/// The sound of something read to its end, which the first is answered by:
/// an A major chord, come to rest on (E, A, C sharp).
final Uint8List finishSound = _make(
  const [(0.0, 329.63, 0.8), (0.17, 440.0, 1.0), (0.36, 554.37, 0.62)],
  seconds: 2.6,
  peak: 0.2,
);

/// What rings in a note: a multiple of its pitch, how strongly, and in how
/// many seconds it falls to a third. The higher ones go first, as in a
/// felted piano's.
const _rings = [(1.0, 1.0, 0.62), (2.0, 0.2, 0.3), (3.0, 0.07, 0.16), (5.4, 0.018, 0.05)];

/// [notes], each when it is struck, its pitch and how strongly, for
/// [seconds]; [peak] is how loud the loudest moment is, well under the voice,
/// and [ring] how many times as long as [_rings] says they ring.
Uint8List _make(List<(double, double, double)> notes, {required double seconds, required double peak, double ring = 1}) {
  final n = (chimeRate * seconds).round();
  final mix = Float64List(n);
  // Struck with felt, not a hammer: no click.
  final attack = (chimeRate * 0.014).round();
  for (final (at, pitch, force) in notes) {
    final from = (at * chimeRate).round();
    for (final (times, strength, fall) in _rings) {
      // A ringing resonator: each sample from the two before it.
      final w = 2 * math.pi * pitch * times / chimeRate;
      final r = math.exp(-1 / (fall * ring * chimeRate));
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
  final close = (chimeRate * 0.4).round();
  final out = Int16List(n);
  for (var i = 0; i < n; i++) {
    final left = n - 1 - i;
    out[i] = (mix[i] / loudest * peak * (left < close ? left / close : 1) * 32767).round();
  }
  return out.buffer.asUint8List();
}
