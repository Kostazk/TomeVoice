import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/chimes.dart';
import 'package:tomevoice_spike/prefs.dart';

void main() {
  test('the two sounds are quiet, short, and start and stop without a click', () {
    for (final (sound, peak, least, most) in [(startSound, 0.16, 3.0, 4.5), (finishSound, 0.2, 1.5, 3.0)]) {
      final pcm = Int16List.view(sound.buffer);
      final loudest = pcm.fold(0, (m, v) => v.abs() > m ? v.abs() : m);
      expect(loudest / 32767, closeTo(peak, 0.001));
      expect(pcm.length / chimeRate, inInclusiveRange(least, most));
      expect(pcm.take(40).every((v) => v.abs() < 60), isTrue);
      expect(pcm.skip(pcm.length - 200).every((v) => v.abs() < 60), isTrue);
      // Never a jump from one sample to the next.
      var step = 0;
      for (var i = 1; i < pcm.length; i++) {
        step = math.max(step, (pcm[i] - pcm[i - 1]).abs());
      }
      expect(step, lessThan(900));
    }
  });

  test('each is on until turned off, and stays off', () {
    expect(ListeningPrefs.fromJson(const {}).startSound, isTrue);
    expect(ListeningPrefs.fromJson(ListeningPrefs(startSound: false).toJson()).startSound, isFalse);
    expect(ListeningPrefs.fromJson(const {}).finishSound, isTrue);
    expect(ListeningPrefs.fromJson(ListeningPrefs(finishSound: false).toJson()).finishSound, isFalse);
  });
}
