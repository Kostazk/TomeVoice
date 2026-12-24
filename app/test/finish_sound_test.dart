import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/finish_sound.dart';
import 'package:tomevoice_spike/prefs.dart';

void main() {
  test('the sound of the end is quiet, short, and starts and stops without a click', () {
    final pcm = Int16List.view(finishSound.buffer);
    final loudest = pcm.fold(0, (m, v) => v.abs() > m ? v.abs() : m);
    expect(loudest / 32767, closeTo(0.2, 0.001));
    expect(pcm.length / finishSoundRate, inInclusiveRange(1.5, 3.0));
    expect(pcm.take(40).every((v) => v.abs() < 60), isTrue);
    expect(pcm.skip(pcm.length - 200).every((v) => v.abs() < 60), isTrue);
    // Never a jump from one sample to the next.
    for (var i = 1; i < pcm.length; i++) {
      expect((pcm[i] - pcm[i - 1]).abs(), lessThan(900));
    }
  });

  test('it is on until turned off, and stays off', () {
    expect(ListeningPrefs.fromJson(const {}).finishSound, isTrue);
    expect(ListeningPrefs.fromJson(ListeningPrefs(finishSound: false).toJson()).finishSound, isFalse);
  });
}
