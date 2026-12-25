// An article read in the recording its site made of it (recordings.dart):
// fetched, going on from where it was cut short; listened to while it
// plays, first where the reader is; what was heard kept; and the voice
// reading instead when it cannot be had.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_audio/tomevoice_audio.dart';
import 'package:tomevoice_document/tomevoice_document.dart' hide SpokenText;
import 'package:tomevoice_spike/article_recording.dart';
import 'package:tomevoice_spike/narration.dart';
import 'package:tomevoice_spike/recordings.dart';

import 'recording_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  setUp(() {
    HttpOverrides.global = null;
    dir = Directory.systemTemp.createTempSync('tv_recordings');
  });
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  ReadingLayout layoutOf(List<String> sentences) =>
      ReadingLayout.build(ingestBytes(utf8.encode(sentences.join(' ')), filename: 'made.txt'));

  final about = ArticleRecording(url: Uri.parse('https://cdn.example/tts/1.mp3'), seconds: 300);

  /// The recording [read] of an article, on the phone.
  SiteRecording recordingOf(MadeReading read) {
    File('${dir.path}/recording/sound')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    return SiteRecording.forTests('a', dir.path, about, decode: read.decode, ear: read.ear);
  }

  group('read in it', () {
    test('a sentence is ready long before the whole was listened to, where the reader is', () async {
      final sentences = madeSentences(150);
      final read = MadeReading(sentences);
      final layout = layoutOf(sentences);
      final at = layout.units.indexWhere((u) => u.text == sentences[90]);
      final r = recordingOf(read);
      final f = (await r.settled(layout, at))!;
      expect(f.all, isFalse);
      expect(f.stretches[at]!.from / 1000, closeTo(read.starts[90]!, .6));
      expect(r.listened, allOf(greaterThan(0), lessThan(1)));
      // Another place is gone to at once.
      final other = (await r.settled(layout, at - 60))!;
      expect(other.stretches[at - 60]!.from / 1000, closeTo(read.starts[30]!, .6));
      r.stop();
      expect(r.listened, isNull);
    });

    test('each is cut from where it begins to the next, with its words, and at the speed', () async {
      final sentences = madeSentences(30);
      final read = MadeReading(sentences, leftOut: {10});
      final layout = layoutOf(sentences);
      final r = recordingOf(read);
      final n = ArticleNarration(recordingOf: () => r, layout: () => layout, chosen: () => true);
      int unit(int i) => layout.units.indexWhere((u) => u.text == sentences[i]);
      expect(n.at(unit(5)), NarrationRole.recorded, reason: 'not known yet');
      final f = (await r.settled(layout, unit(5)))!;
      final five = (await n.make(unit(5), settings: const PipelineSettings(), pauseAfterMs: 500))!;
      final stretch = f.stretches[unit(5)]!;
      expect(five.totalFrames, closeTo((stretch.to - stretch.from) * narrationRate / 1000, 50));
      expect(five.timings.length, sentences[5].split(' ').length);
      expect(five.timings.last.frameEnd, five.totalFrames);
      final fast = (await n.make(unit(5), settings: const PipelineSettings(speedScale: 2), pauseAfterMs: 500))!;
      expect(fast.totalFrames / five.totalFrames, closeTo(.5, .05));

      final none = await n.make(unit(10), settings: const PipelineSettings(), pauseAfterMs: 500);
      expect(none!.totalFrames, 0);
      expect(n.at(unit(10)), NarrationRole.passed);
      while (r.listened != null) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(r.following!.all, isTrue);

      // Opened again, nothing is listened to: what was heard is kept.
      final again = SiteRecording.forTests('a', dir.path, about,
          decode: read.decode, ear: (_) => throw StateError('listened again'));
      expect((await again.settled(layout, unit(20)))!.stretches, r.following!.stretches);
      expect(again.problem, isNull);
    });

    test('one the phone cannot listen to is left to the voice, which says why', () async {
      final sentences = madeSentences(30);
      final read = MadeReading(sentences);
      final layout = layoutOf(sentences);
      File('${dir.path}/recording/sound')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1]);
      final r = SiteRecording.forTests('a', dir.path, about, decode: read.decode, ear: (_) => throw StateError('no'));
      final n = ArticleNarration(recordingOf: () => r, layout: () => layout, chosen: () => true);
      expect(n.at(0), NarrationRole.recorded);
      await expectLater(
          n.make(0, settings: const PipelineSettings(), pauseAfterMs: 0), throwsA(isA<RecordingProblem>()));
      expect(n.at(0), NarrationRole.voiced);
      expect(n.unplayed, contains('lined up'));
      expect(r.listened, isNull);
      r.again();
      expect(n.at(0), NarrationRole.recorded);
    });

    test('nobody waits for a sentence the reader has left', () async {
      final sentences = madeSentences(150);
      final read = MadeReading(sentences);
      final layout = layoutOf(sentences);
      final r = recordingOf(read);
      var left = false;
      final waited = r.settled(layout, 0, stale: () => left);
      left = true;
      expect(await waited, isNull);
      r.stop();
      expect(r.problem, isNotNull);
      await r.remove();
      expect((r.here, r.problem, Directory('${dir.path}/recording').existsSync()), (false, null, false));
    });
  });

  group('kept with its article', () {
    test('noted, forgotten when the page has none any more, and taken along when it is got again', () async {
      final all = Recordings.instance;
      final old = Directory('${dir.path}/old')..createSync(), fresh = Directory('${dir.path}/fresh')..createSync();
      addTearDown(() => ['old', 'fresh'].forEach(all.forget));
      expect(all.of('old', old.path), isNull);
      expect(await all.note('old', old.path, null), isFalse);
      expect(await all.note('old', old.path, about), isTrue);
      expect(all['old']!.about.url, about.url);
      expect(all['old']!.here, isFalse);
      expect(await all.note('old', old.path, null), isTrue);
      expect(all.of('old', old.path), isNull);

      await all.note('old', old.path, about);
      File('${old.path}/recording/sound')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      all.forget('old');
      expect(all.of('old', old.path)!.here, isTrue);
      expect(await all.note('old', old.path, null), isFalse, reason: 'it is on the phone');
      await all.move('old', old.path, 'fresh', fresh.path);
      expect(all['fresh']!.here, isTrue);
      expect(all['fresh']!.bytes, 3);
      expect(all['fresh']!.about.url, about.url);
    });
  });

  group('fetched', () {
    late HttpServer server;
    final body = [for (var i = 0; i < 200000; i++) i % 251];
    final asked = <String?>[];
    var cutAt = 0;
    setUp(() async {
      asked.clear();
      cutAt = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((q) async {
        final range = q.headers.value('range');
        asked.add(range);
        final res = q.response;
        try {
          if (q.uri.path == '/page') {
            res.headers.contentType = ContentType.html;
            res.write('<html></html>');
          } else if (q.uri.path == '/gone') {
            res.statusCode = 404;
          } else {
            final from = range == null ? 0 : int.parse(RegExp(r'\d+').firstMatch(range)![0]!);
            if (range != null) {
              res.statusCode = 206;
              res.headers.set('content-range', 'bytes $from-${body.length - 1}/${body.length}');
            }
            res.contentLength = body.length - from;
            if (cutAt > from) {
              final socket = await res.detachSocket();
              socket.add(body.sublist(from, cutAt));
              await socket.flush();
              socket.destroy();
              return;
            }
            res.add(body.sublist(from));
          }
          await res.close();
        } on Object {
          // The app hung up.
        }
      });
    });
    tearDown(() => server.close(force: true));

    Future<void> get(String path, File to, {String? hash, int? bytes, bool Function()? cancelled}) => fetchInto(
          Uri.parse('http://127.0.0.1:${server.port}$path'),
          to,
          hash: hash,
          bytes: bytes,
          onProgress: (_, __) {},
          cancelled: cancelled ?? () => false,
        );

    test('whole, and going on from where it was cut short', () async {
      final to = File('${dir.path}/f/sound');
      cutAt = 120000;
      await expectLater(get('/a.mp3', to), throwsA(isA<IOException>()));
      expect(to.existsSync(), isFalse);
      cutAt = 0;
      await get('/a.mp3', to, hash: sha256.convert(body).toString());
      expect(to.readAsBytesSync(), body);
      expect(asked, [null, matches(r'^bytes=\d+-$')]);
      expect(to.parent.listSync(), hasLength(1), reason: 'nothing is left beside it');
    });

    test('a page, one that has gone, and a damaged one are not taken for it', () async {
      final to = File('${dir.path}/f/sound');
      await expectLater(get('/page', to), throwsA(isA<RecordingProblem>()));
      await expectLater(get('/gone', to), throwsA(isA<RecordingProblem>()));
      await expectLater(get('/a.mp3', to, hash: 'not it'), throwsA(isA<RecordingProblem>()));
      expect(to.existsSync(), isFalse);
      var turns = 0;
      await expectLater(get('/a.mp3', to, cancelled: () => turns++ > 0), throwsA(isA<FetchCancelled>()));
      await get('/a.mp3', to, bytes: body.length);
      expect(to.readAsBytesSync(), body);
    });
  });
}
