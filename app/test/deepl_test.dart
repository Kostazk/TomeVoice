// DeepL, with a key of the reader's: kept once it has answered to it, sent
// what is to be translated and no more, and what it cannot do is said in
// words. The server is one on this computer.
//
// No test binding here: with one, every HttpClient answers 400.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/deepl.dart';

import 'support/deepl_server.dart';

void main() {
  late Directory tmp;
  late DeepLTestServer server;
  late DeepL deepl;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tv_deepl');
    server = await DeepLTestServer.start();
    deepl = server.client();
  });

  tearDown(() async {
    await server.close();
    tmp.deleteSync(recursive: true);
  });

  Matcher says(String words) => throwsA(isA<DeepLProblem>().having((e) => e.message, 'said', contains(words)));

  test('a key goes to the address of its plan', () {
    expect(DeepL.homeOf('0123:fx').host, 'api-free.deepl.com');
    expect(DeepL.homeOf('0123').host, 'api.deepl.com');
  });

  test('a key is kept once DeepL answers to it, and forgotten when asked', () async {
    await expectLater(deepl.connect(tmp, 'my password'), says('does not look like'));
    await expectLater(deepl.connect(tmp, 'another-key-of-a-test-and-nothing-else'), says('does not know that key'));
    expect(deepl.connected, isFalse);
    expect(tmp.listSync(), isEmpty);

    await deepl.connect(tmp, '  ${DeepLTestServer.key}\n');
    expect((deepl.connected, deepl.free, deepl.usage), (true, true, (used: 1000, most: 500000)));
    final again = server.client();
    await again.open(tmp);
    expect(again.connected, isTrue);

    await deepl.disconnect();
    expect(deepl.connected, isFalse);
    expect([for (final f in tmp.listSync().whereType<File>()) f.readAsStringSync()].join(), isNot(contains('nothing-else')));
    await expectLater(deepl.translate(['uno']), says('not set up'));
  });

  test('each text comes back in the language asked for, in its order', () async {
    await deepl.connect(tmp, DeepLTestServer.key);
    server.says = (t) => ' ${t.toUpperCase()}\n twice ';
    expect(await deepl.translate(['uno', 'δύο'], from: 'es', about: 'El molino'), ['UNO twice', 'ΔΎΟ twice']);
    expect(server.asked.single, {
      'text': ['uno', 'δύο'],
      'target_lang': 'EN-GB',
      'source_lang': 'ES',
      'context': 'El molino',
      'model_type': 'prefer_quality_optimized',
    });
    await deepl.translate(['the mill'], from: 'en', to: 'el');
    expect((server.asked.last['target_lang'], server.asked.last['source_lang']), ('EL', 'EN'));
    // One it is not known to take is left to it to find out.
    await deepl.translate(['unan'], from: 'br');
    expect(server.asked.last.keys, isNot(contains('source_lang')));
    expect(await deepl.translate(const []), isEmpty);
    expect(server.asked.length, 3);
  });

  test('busy, it is asked again a few times; what will not pass is said at once', () async {
    await deepl.connect(tmp, DeepLTestServer.key);
    server.refusals.addAll([(429, '0'), (503, null)]);
    expect(await deepl.translate(['uno']), ['In English: uno']);
    server.refusals.addAll([(429, null), (429, null), (429, null), (429, null)]);
    await expectLater(deepl.translate(['uno']), says('busy'));
    expect(server.refusals, isEmpty);
    server.refusals.addAll([(456, null), (400, null)]);
    await expectLater(deepl.translate(['uno']), says('used up'));
    await expectLater(deepl.translate(['uno']), says('(400)'));
    expect(server.asked.length, 1);
    await server.close();
    await expectLater(deepl.translate(['uno']), says('Could not reach DeepL'));
  });

  test('large numbers are written with commas', () {
    expect([999, 1000, 1234567].map(inThousands), ['999', '1,000', '1,234,567']);
  });
}
