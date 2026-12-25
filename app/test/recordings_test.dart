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

  group('while it is fetched', () {
    late HttpServer server;
    final body = List.filled(4 << 20, 7);

    /// How much of it the site gives, and how much before it hangs up.
    var gives = 0, cutAt = 0;
    var asked = 0;
    setUp(() async {
      gives = cutAt = asked = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((q) async {
        asked++;
        final range = q.headers.value('range');
        var at = range == null ? 0 : int.parse(RegExp(r'\d+').firstMatch(range)![0]!);
        final res = q.response;
        if (range != null) {
          res.statusCode = 206;
          res.headers.set('content-range', 'bytes $at-${body.length - 1}/${body.length}');
        }
        res.contentLength = body.length - at;
        final socket = await res.detachSocket();
        try {
          while (at < body.length) {
            final to = [gives, at + 65536, if (cutAt > 0) cutAt].reduce((a, b) => a < b ? a : b);
            if (to > at) {
              socket.add(body.sublist(at, at = to));
              await socket.flush();
            }
            if (cutAt > 0 && at >= cutAt) {
              cutAt = 0;
              return socket.destroy();
            }
            if (to >= gives) await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          await socket.close();
        } on Object {
          // The app hung up.
        }
      });
      SiteRecording.retries = const [Duration(milliseconds: 20)];
    });
    tearDown(() => server.close(force: true));

    SiteRecording comingOf(MadeReading read, {bool wifi = true}) => SiteRecording.forTests(
        'a', dir.path, ArticleRecording(url: Uri.parse('http://127.0.0.1:${server.port}/a.mp3')),
        decode: read.decode, ear: read.ear, mayFetch: () async => wifi);

    for (final guess in [1.03, .97]) {
      test('it plays from the first that comes, its length thought ${guess > 1 ? 'more' : 'less'} than it is', () async {
        final sentences = madeSentences(150);
        final read = MadeReading(sentences)..guess = guess;
        final layout = layoutOf(sentences);
        final r = comingOf(read);
        final n = ArticleNarration(recordingOf: () => r, layout: () => layout, chosen: () => true);
        expect(n.at(0), NarrationRole.recorded);
        gives = body.length ~/ 8;
        // Nobody asked for it by name: Play is enough.
        final first = (await n.make(0, settings: const PipelineSettings(), pauseAfterMs: 0))!;
        expect(first.timings.length, sentences[0].split(' ').length);
        expect((r.here, r.fetching), (false, true));
        final five = layout.units.indexWhere((u) => u.text == sentences[5]);
        expect((await n.make(five, settings: const PipelineSettings(), pauseAfterMs: 0))!.totalFrames, greaterThan(0));
        // Far ahead, it waits for what is still on its way.
        final far = layout.units.indexWhere((u) => u.text == sentences[120]);
        var there = false;
        final later = n.make(far, settings: const PipelineSettings(), pauseAfterMs: 0).whenComplete(() => there = true);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(there, isFalse);
        gives = body.length;
        expect((await later)!.totalFrames, greaterThan(0));
        while (r.fetching || r.listened != null) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect((r.here, r.problem, r.following!.all), (true, null, true));
        for (var i = 0; i < sentences.length; i += 7) {
          final u = layout.units.indexWhere((u) => u.text == sentences[i]);
          expect(r.following!.stretches[u]!.from / 1000, closeTo(read.starts[i]!, .6), reason: 'sentence $i');
        }
        expect(r.following!.stretches.last!.to / 1000, closeTo(read.seconds, 1.5));

        // What was heard holds for the whole of it.
        final again = SiteRecording.forTests('a', dir.path, about,
            decode: read.decode, ear: (_) => throw StateError('listened again'));
        expect((await again.settled(layout, far))!.stretches, r.following!.stretches);
      });
    }

    test('a lost connection is taken up again by itself', () async {
      final sentences = madeSentences(60);
      final read = MadeReading(sentences);
      final r = comingOf(read);
      gives = body.length;
      cutAt = body.length ~/ 2;
      final f = await r.settled(layoutOf(sentences), 0);
      expect(f, isNotNull);
      while (r.fetching) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect((r.here, r.problem, asked), (true, null, 2));
      r.stop();
    });

    test('off Wi-Fi the voice reads, and says what it waits for', () async {
      final sentences = madeSentences(10);
      final read = MadeReading(sentences);
      final layout = layoutOf(sentences);
      final r = comingOf(read, wifi: false);
      final n = ArticleNarration(recordingOf: () => r, layout: () => layout, chosen: () => true);
      expect(n.at(0), NarrationRole.recorded);
      await expectLater(
          n.make(0, settings: const PipelineSettings(), pauseAfterMs: 0), throwsA(isA<RecordingProblem>()));
      expect((n.at(0), n.at(1), r.waitsForWifi, asked), (NarrationRole.voiced, NarrationRole.voiced, true, 0));
      expect(n.unplayed, contains('waits for Wi-Fi'));
      // Asked for by name, it comes.
      gives = body.length;
      await r.fetch();
      expect((n.at(0), r.here), (NarrationRole.recorded, true));
    });

    test('stopped, it is not fetched again unasked', () async {
      final sentences = madeSentences(60);
      final read = MadeReading(sentences);
      final layout = layoutOf(sentences);
      final r = comingOf(read);
      gives = body.length ~/ 100;
      final waited = r.settled(layout, 0);
      while (r.progress == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      r.stop();
      await expectLater(waited, throwsA(isA<RecordingProblem>()));
      expect(r.problem, startsWith('Stopped'));
      expect((r.leftToVoice(), asked), (true, 1));
    });

    test('stopped and chosen again at once, it goes on, though the site keeps it waiting', () async {
      final read = MadeReading(madeSentences(60));
      final r = comingOf(read);
      gives = body.length ~/ 100;
      unawaited(r.fetch());
      while (r.progress == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      r.stop();
      expect(r.fetching, isFalse);
      expect(r.problem, startsWith('Stopped'));
      await r.fetch();
      expect(r.problem, isNull);
      gives = body.length;
      for (var i = 0; !r.here && i < 500; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect((r.here, r.problem, r.fetching, asked), (true, null, false, 2));
    });

    test('its article taken away meanwhile, nothing more is fetched for it', () async {
      final read = MadeReading(madeSentences(60));
      final layout = layoutOf(madeSentences(60));
      final all = Recordings.instance;
      final d = Directory('${dir.path}/going')..createSync();
      await all.note('going', d.path, ArticleRecording(url: Uri.parse('http://127.0.0.1:${server.port}/a.mp3')));
      final r = all['going']!
        ..decode = read.decode
        ..ear = read.ear
        ..mayFetch = () async => true;
      // The site has been asked, and nothing has come yet.
      unawaited(r.fetch());
      final waited = expectLater(r.settled(layout, 0), throwsA(isA<RecordingProblem>()));
      while (asked == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      all.forget('going');
      gives = body.length;
      await waited;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect((r.here, asked), (false, 1));
    });
  });

  group('kept with its article', () {
    test('noted, forgotten when the page has none any more, and taken along when it is got again', () async {
      final all = Recordings.instance;
      final old = Directory('${dir.path}/old')..createSync(), fresh = Directory('${dir.path}/fresh')..createSync();
      addTearDown(() => ['old', 'fresh'].forEach(all.forget));
      expect(all.of('old', old.path), isNull);
      expect(all.lookedFor(old.path), isFalse);
      expect(await all.note('old', old.path, null), isFalse);
      expect(all.lookedFor(old.path), isTrue, reason: 'its page has none, and need not be asked again');
      expect(all.of('old', old.path), isNull);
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

    test('its sound goes once the article is finished, but not from under its listener', () async {
      final all = Recordings.instance;
      final sentences = madeSentences(20);
      final read = MadeReading(sentences);
      Directory made(String id) {
        final d = Directory('${dir.path}/$id')..createSync();
        addTearDown(() => all.forget(id));
        File('${d.path}/recording/sound')
          ..createSync(recursive: true)
          ..writeAsBytesSync([1, 2, 3]);
        return d;
      }

      final shut = made('shut'), open = made('open'), heard = made('heard');
      for (final d in [open, heard]) {
        await all.note(d.uri.pathSegments.lastWhere((s) => s.isNotEmpty), d.path, about);
      }
      final r = all['heard']!
        ..decode = read.decode
        ..ear = read.ear;
      await r.settled(layoutOf(sentences), 0);
      expect(await all.clear([('shut', shut.path), ('open', open.path), ('heard', heard.path)]), isTrue);
      bool has(Directory d) => File('${d.path}/recording/sound').existsSync();
      expect((has(shut), has(open), has(heard)), (false, false, true));
      expect((all['open']!.here, all['open']!.about.url), (false, about.url));
      r.stop();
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
          } else if (q.uri.path == '/packed') {
            // Whatever it was asked for: packed, and no word of how long.
            if (range != null) {
              res.statusCode = 206;
              res.headers.set('content-range', 'bytes 5-${body.length - 1}/${body.length}');
            }
            res.headers.set('content-encoding', 'gzip');
            res.add(gzip.encode(body));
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

    test('packed by the site, though asked for as it is', () async {
      final sum = sha256.convert(body).toString();
      final to = File('${dir.path}/f/words');
      await get('/packed', to, bytes: body.length, hash: sum);
      expect(to.readAsBytesSync(), body);
      // One it goes on with is not of the same bytes: from the start again.
      final again = File('${dir.path}/f/again');
      File('${again.path}.part').writeAsBytesSync(body.sublist(0, 5));
      asked.clear();
      await get('/packed', again, bytes: body.length, hash: sum);
      expect(again.readAsBytesSync(), body);
      expect(asked, ['bytes=5-', null]);
      final unknown = File('${dir.path}/f/unknown');
      await get('/packed', unknown);
      expect(unknown.readAsBytesSync(), body);
      expect(to.parent.listSync(), hasLength(3), reason: 'nothing is left beside them');
    });

    test('a page, one that has gone, and a damaged one are not taken for it', () async {
      final to = File('${dir.path}/f/sound');
      await expectLater(get('/page', to), throwsA(isA<RecordingProblem>()));
      await expectLater(get('/gone', to), throwsA(isA<RecordingProblem>()));
      await expectLater(get('/a.mp3', to, hash: 'not it'), throwsA(isA<RecordingProblem>()));
      expect(to.existsSync(), isFalse);
      await expectLater(get('/a.mp3', to, cancelled: () => true), throwsA(isA<FetchCancelled>()));
      expect(to.existsSync(), isFalse);
      await get('/a.mp3', to, bytes: body.length);
      expect(to.readAsBytesSync(), body);
    });
  });
}
