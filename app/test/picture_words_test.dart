// The phone's reader of the words in a picture: in the post's own language,
// then in English, and never waited on for ever.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/ocr.dart';
import 'package:tomevoice_spike/picture_words.dart';

const _channel = MethodChannel('tomevoice/tts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  final asked = <String>[];
  late FutureOr<Object?> Function(String language) answer;

  setUp(() {
    asked.clear();
    tmp = Directory.systemTemp.createTempSync('tv_words');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method != 'comicOcr') {
        asked.add(call.method);
        return null;
      }
      final language = (call.arguments as Map)['languages'] as String;
      asked.add(language);
      return answer(language);
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    tmp.deleteSync(recursive: true);
  });

  /// A reader with its data here already.
  PhonePictureReader reader() {
    final r = PhonePictureReader(tmp);
    for (final code in ['eng', 'ell']) {
      final l = ocrLanguageByCode(code)!;
      final file = OcrData.instance.fileOf(l)..parent.createSync(recursive: true);
      file.openSync(mode: FileMode.write)
        ..truncateSync(l.bytes)
        ..closeSync();
    }
    return r;
  }

  Map<String, Object?> lines(List<String> said, {double sure = 95}) => {
        'width': 1000,
        'height': 800,
        'lines': [
          for (final (i, t) in said.indexed)
            {'t': t, 'l': 50, 'tp': 100 + i * 42, 'r': 950, 'b': 130 + i * 42, 'c': sure},
        ],
      };

  test('a page in a post’s own language', () async {
    answer = (_) => lines(['Ο μύλος στεκόταν δίπλα στο ποτάμι εδώ και', 'τετρακόσια χρόνια, και ακόμα γυρίζει κάθε μέρα.']);
    final r = reader();
    expect(r.toFetch('el'), 0);
    expect(await r.read(Uint8List(1), language: 'el'),
        ['Ο μύλος στεκόταν δίπλα στο ποτάμι εδώ και τετρακόσια χρόνια, και ακόμα γυρίζει κάθε μέρα.']);
    expect(asked, ['ell']);
    r.done();
    await Future<void>.delayed(Duration.zero);
    expect(asked.last, 'comicOcrRelease');
  });

  test('names in Latin letters in a page in Greek', () async {
    answer = (l) => l == 'ell'
        ? lines(['Το λογισμικό Ρτεάαίος. της Ιηίε]]εχα, εἶναι', 'γνωστό απὀ τις έρευνες που έγιναν πέρυσι στην Αθήνα.'], sure: 76)
        : lines(['To λογισμικό Predator. της Intellexa, civat', 'γνωστό and τις έρευνες που έγιναν πέρυσι στην Αθήνα.'], sure: 76);
    expect(await reader().read(Uint8List(1), language: 'el'),
        ['Το λογισμικό Predator. της Intellexa, είναι γνωστό από τις έρευνες που έγιναν πέρυσι στην Αθήνα.']);
    expect(asked, ['ell', 'ell+eng']);
  });

  test('a second reading that fails leaves the first', () async {
    answer = (l) => l == 'ell'
        ? lines(['Η εταιρεία Ιηίε]]εχα έγινε γνωστή από τις', 'έρευνες που έγιναν πέρυσι στην Αθήνα και στη Θεσσαλονίκη.'])
        : throw PlatformException(code: 'ocr');
    expect(await reader().read(Uint8List(1), language: 'el'), hasLength(1));
    expect(asked, ['ell', 'ell+eng']);
  });

  test('an English page under words in another language', () async {
    answer = (l) => l == 'ell' ? lines(['Τπε mιll']) : lines(['The mill had stood by the river for longer than', 'anybody in the village could say for certain.']);
    expect(await reader().read(Uint8List(1), language: 'el'), hasLength(1));
    expect(asked, ['ell', 'eng']);
  });

  test('a photograph has none', () async {
    answer = (_) => lines([]);
    expect(await reader().read(Uint8List(1), language: 'en'), isEmpty);
    expect(asked, ['eng'], reason: 'once is enough');
  });

  test('what is to be fetched first', () {
    final r = PhonePictureReader(tmp);
    expect(r.toFetch('en'), ocrLanguageByCode('eng')!.bytes);
    expect(r.toFetch(null), ocrLanguageByCode('eng')!.bytes);
    expect(r.toFetch('el'), ocrLanguageByCode('ell')!.bytes + ocrLanguageByCode('eng')!.bytes);
  });
}
