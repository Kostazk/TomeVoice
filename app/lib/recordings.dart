// An article heard in the recording its own site made of it
// (article_recording.dart): fetched when Play is pressed, on Wi-Fi, and
// listened to on the phone to find where each sentence of the text is in it
// (recording_match.dart); and played as a book's own narration is, a sentence
// at a time, at any speed. An article that has one is read in it, unless a
// voice was picked for it; and once the article is finished, it goes.
//
// It plays as it comes: from the first sentences found, seconds after its
// first sound is here, while the rest of it is fetched and listened to
// ahead of the reader.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:tomevoice_audio/tomevoice_audio.dart';
import 'package:tomevoice_document/tomevoice_document.dart' hide SpokenText;

import 'article_recording.dart';
import 'auto_download.dart' show onWifi;
import 'keep_alive.dart';
import 'narration.dart';
import 'prefs.dart';
import 'recording_match.dart';
import 'safe_file.dart';
import 'scheduler.dart';
import 'sources/net.dart';
import 'speech_ear.dart';
import 'speech_service.dart';
import 'voice_first.dart';

/// Called off by the reader.
class FetchCancelled implements Exception {
  const FetchCancelled();
}

/// What went wrong, in words for the reader.
class RecordingProblem implements Exception {
  const RecordingProblem(this.message, {this.passing = false});
  final String message;

  /// Whether it may be over in a while.
  final bool passing;
  @override
  String toString() => message;
}

String _said(Object e) => switch (e) {
      RecordingProblem(:final message) => message,
      FileSystemException(osError: OSError(errorCode: 28)) => 'The phone is full. Free some space, then try again.',
      TimeoutException() || IOException() => 'The connection stopped. Try again: it goes on from where it was.',
      _ => 'The recording could not be read.',
    };

/// Fetches [url] into [to]. One cut short keeps what came in a file beside
/// it, and the next goes on from there. [onProgress] is told how much of it
/// can be read there already. [bytes] and [hash]: what it must be, when that
/// is known. [page]: the one it was found on, whose site is named
/// as a browser names it: some give their sound to no one else.
Future<void> fetchInto(
  Uri url,
  File to, {
  int? bytes,
  String? hash,
  Uri? page,
  required void Function(int got, int? total) onProgress,
  required bool Function() cancelled,
  HttpClient Function() newClient = HttpClient.new,
  Duration stall = const Duration(seconds: 30),
  int most = 700 << 20,
}) async {
  final part = File('${to.path}.part');
  // How long the file it is a part of was: another by now starts again.
  final whole = File('${to.path}.whole');
  await to.parent.create(recursive: true);
  final client = newClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..autoUncompress = false;
  Future<void> startOver() async {
    if (await part.exists()) await part.delete();
    if (await whole.exists()) await whole.delete();
  }

  try {
    for (var attempt = 0;; attempt++) {
      var have = await part.exists() ? await part.length() : 0;
      final before = bytes ?? (await whole.exists() ? int.tryParse(await whole.readAsString()) : null);
      if (have > 0 && (before == null || have > before)) {
        await startOver();
        have = 0;
      }
      if (have > 0 && have == before) break;
      final ask = await client.getUrl(url);
      ask.headers
        ..set(HttpHeaders.userAgentHeader, Net.userAgent)
        ..set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (page != null) ask.headers.set(HttpHeaders.refererHeader, '${page.origin}/');
      if (have > 0) ask.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      final got = await ask.close().timeout(stall);
      final resumed = got.statusCode == HttpStatus.partialContent && have > 0;
      // Packed, though it was asked for as it is: some stores send text so
      // whatever they are asked. How long it says it is is then of the
      // packed, and the part here is of the unpacked.
      final packing = got.headers.value(HttpHeaders.contentEncodingHeader)?.trim().toLowerCase();
      final packed = packing != null && packing.isNotEmpty && packing != 'identity';
      final total = resumed
          ? int.tryParse(got.headers.value(HttpHeaders.contentRangeHeader)?.split('/').last.trim() ?? '')
          : (got.contentLength > 0 && !packed ? got.contentLength : null);
      final other = resumed && (packed || total != before);
      if ((got.statusCode == HttpStatus.requestedRangeNotSatisfiable || other) && attempt == 0) {
        unawaited(got.drain<void>().catchError((Object _) {}));
        await startOver();
        continue;
      }
      if (got.statusCode != HttpStatus.ok && !resumed) {
        unawaited(got.drain<void>().catchError((Object _) {}));
        final gone = const {401, 403, 404, 410}.contains(got.statusCode);
        throw RecordingProblem(
            gone
                ? 'The site no longer gives that recording. “Get it again from the site” looks for it anew.'
                : 'The site did not give the recording just now (${got.statusCode}).',
            passing: !gone);
      }
      if (got.headers.contentType?.subType == 'html') {
        throw const RecordingProblem('The site gave a page in place of the recording.');
      }
      if (packed && packing != 'gzip' && packing != 'x-gzip') {
        throw RecordingProblem('The site gave the recording packed in a way the app does not know ($packing).');
      }
      if ((total ?? 0) > most) throw const RecordingProblem('That recording is too big to keep on the phone.');
      if (bytes == null && total != null) await whole.writeAsString('$total');
      var at = resumed ? have : 0;
      final into = await part.open(mode: resumed ? FileMode.append : FileMode.write);
      try {
        final Stream<List<int>> coming = got.timeout(stall);
        await for (final chunk in packed ? coming.transform(gzip.decoder) : coming) {
          if (cancelled()) throw const FetchCancelled();
          at += chunk.length;
          if (at > (bytes ?? most)) throw const RecordingProblem('That recording is too big to keep on the phone.');
          await into.writeFrom(chunk);
          onProgress(at, total ?? bytes);
        }
      } finally {
        await into.close();
      }
      if (at != (total ?? at) || (bytes != null && at != bytes)) throw const HttpException('The download was cut short');
      break;
    }
    if (hash != null) {
      if (await _sumOf(part.path) != hash) {
        await startOver();
        throw const RecordingProblem('It arrived damaged. Try again.');
      }
    }
    await part.rename(to.path);
    if (await whole.exists()) await whole.delete();
  } finally {
    client.close(force: true);
  }
}

/// Apart, so the closure sent to the other isolate takes only the path.
Future<String> _sumOf(String path) =>
    Isolate.run(() async => (await sha256.bind(File(path).openRead()).first).toString());

/// The small speech model that finds an article's words in its recording:
/// fetched with the first recording, and kept for all. Removed in Settings,
/// with the other article models.
class EarModel extends ChangeNotifier {
  EarModel._();
  static final instance = EarModel._();

  static const name = 'Whisper tiny';
  static const megabytes = 42;
  static const size = '$megabytes MB';
  static const _from = 'https://huggingface.co/onnx-community/whisper-tiny_timestamped/resolve/'
      '517244293732ee2d58139af5814231b7e6830a0d/';
  static const _files = [
    (
      name: 'encoder.onnx',
      at: 'onnx/encoder_model_quantized.onnx',
      bytes: 10097109,
      hash: 'd4397fbfed1975bb5dd1bedb748808367331c85293f54cbc927774728daec2b2',
    ),
    (
      name: 'decoder.onnx',
      at: 'onnx/decoder_model_merged_quantized.onnx',
      bytes: 30730264,
      hash: 'ced2053c1aa8ff7048927197416a5c169f50010e7b280e5d564b46a991fca011',
    ),
    (
      name: 'words.json',
      at: 'vocab.json',
      bytes: 1036584,
      hash: '50d6a919f0a0601d56a04eb583c780d18553aa388254ba3158eb6a00f13e2c1a',
    ),
  ];

  /// The folder of it, in the library's: never backed up (keptOnPhone in
  /// backup.dart).
  static const folder = 'ear';

  Directory? _dir;

  /// The library is in [root].
  void attach(Directory root) => _dir = Directory('${root.path}/$folder');

  File _file(String name) => File('${_dir!.path}/$name');

  bool get here => _dir != null && _files.every((f) => _file(f.name).existsSync());

  /// Fetched before it is asked for, an article with a recording having been
  /// saved, so that Play need not wait for it. On Wi-Fi, and never again by
  /// itself once the reader has removed it.
  Future<void> prepare() async {
    if (here || !(ListeningPrefs.loaded?.earAhead ?? false) || !await onWifi()) return;
    try {
      await fetch(onProgress: (_) {}, cancelled: () => false);
    } on Object {
      // Fetched with the recording, then.
    }
  }

  EarFiles get files =>
      (encoder: _file('encoder.onnx').path, decoder: _file('decoder.onnx').path, words: _file('words.json').path);

  Future<void> _last = Future.value();

  /// Fetched for one article at a time: the next finds it here.
  Future<void> fetch({required void Function(double done) onProgress, required bool Function() cancelled}) {
    final turn = _last.then((_) => _fetch(onProgress, cancelled));
    _last = turn.then((_) {}, onError: (Object _) {});
    return turn;
  }

  Future<void> _fetch(void Function(double done) onProgress, bool Function() cancelled) async {
    if (cancelled()) throw const FetchCancelled();
    if (here) return;
    if (_dir == null) throw const RecordingProblem('The library is not open yet.');
    final all = _files.fold<int>(0, (n, f) => n + f.bytes);
    var before = 0;
    for (final f in _files) {
      if (!_file(f.name).existsSync()) {
        await fetchInto(
          Uri.parse('$_from${f.at}'),
          _file(f.name),
          bytes: f.bytes,
          hash: f.hash,
          onProgress: (got, _) => onProgress((before + got) / all),
          cancelled: cancelled,
        );
      }
      before += f.bytes;
    }
    notifyListeners();
  }

  Future<void> remove() async {
    if (_dir case final dir? when await dir.exists()) await dir.delete(recursive: true);
    if (ListeningPrefs.loaded case final prefs? when prefs.earAhead) {
      prefs.earAhead = false;
      prefs.save();
    }
    notifyListeners();
  }
}

/// The recordings of the library's articles.
class Recordings {
  Recordings._();
  static final instance = Recordings._();

  final _open = <String, ({String dir, SiteRecording? recording})>{};

  /// The one of article [id], whose folder is [dir]; null when its page had
  /// none.
  SiteRecording? of(String id, String dir) {
    final had = _open[id];
    if (had != null && had.dir == dir) return had.recording;
    forget(id);
    SiteRecording? recording;
    try {
      final note = File('$dir/${SiteRecording.noteName}');
      final about = note.existsSync() ? ArticleRecording.fromJson(jsonDecode(note.readAsStringSync())) : null;
      if (about != null) recording = SiteRecording._(id, dir, about);
    } on Object {
      // A note that cannot be read: it has none.
    }
    _open[id] = (dir: dir, recording: recording);
    return recording;
  }

  /// Whether the page of the article in [dir] has been looked at for one.
  bool lookedFor(String dir) => File('$dir/${SiteRecording.noteName}').existsSync();

  /// The one of article [id], once its article has been opened.
  SiteRecording? operator [](String id) => _open[id]?.recording;

  /// Whether article [id] is read in its site's recording, by [prefs]: it has
  /// one, which can be had, and no voice was picked in its place.
  bool reads(String id, ListeningPrefs prefs) {
    final recording = this[id];
    return recording != null && recording.problem == null && prefs.inRecording(id);
  }

  /// Whether any article opened since the app was has one.
  bool get any => _open.values.any((o) => o.recording != null);

  /// Notes that article [id]'s page has the recording [about], or has none:
  /// one that is on the phone already stays. Whether anything changed.
  Future<bool> note(String id, String dir, ArticleRecording? about) async {
    final had = of(id, dir);
    final note = File('$dir/${SiteRecording.noteName}');
    if (about == null) {
      if (had != null && had.here) return false;
      // That it was looked for is noted too.
      await writeSafely(note, '{}');
      forget(id);
      return had != null;
    }
    await writeSafely(note, jsonEncode(about.toJson()));
    if (had == null) {
      _open.remove(id);
      of(id, dir);
    } else {
      had.about = about;
    }
    return true;
  }

  /// Article [old] has been got again from its site as [fresh]: a recording
  /// that is on the phone goes with it, and is lined up with the new text
  /// from what was heard in it.
  Future<void> move(String old, String oldDir, String fresh, String freshDir) async {
    final had = of(old, oldDir);
    if (had == null || !had.here || File('$freshDir/${SiteRecording.folder}/sound').existsSync()) return;
    had._close();
    await Directory('$oldDir/${SiteRecording.folder}').rename('$freshDir/${SiteRecording.folder}');
    final note = File('$freshDir/${SiteRecording.noteName}');
    if (of(fresh, freshDir) == null) await writeSafely(note, jsonEncode(had.about.toJson()));
    forget(fresh);
    of(fresh, freshDir);
  }

  /// Article [id] has gone.
  void forget(String id) => _open.remove(id)?.recording
    ?.._gone = true
    .._close();

  /// Takes the recordings of the articles [finished] (their ids, and their
  /// folders) off the phone. Whether one was left for later, somebody having
  /// listened to it a moment ago.
  Future<bool> clear(Iterable<(String, String)> finished) async {
    var left = false;
    for (final (id, dir) in finished) {
      final sound = Directory('$dir/${SiteRecording.folder}');
      if (!await sound.exists()) continue;
      final open = this[id];
      if (open == null) {
        await sound.delete(recursive: true);
      } else if (open._heardLately) {
        left = true;
      } else {
        await open.remove();
      }
    }
    return left;
  }
}

/// [NarrationDecoder], of a file that may be on its way still (see
/// [decodeOnPlatform]).
typedef GrowingDecoder = Future<DecodedAudio> Function({
  required String path,
  required int offset,
  required int length,
  required int beginUs,
  required int endUs,
  int? whole,
});

/// The recording of one article: on its site, on its way, or on the phone.
class SiteRecording extends ChangeNotifier {
  SiteRecording._(this.id, this._dir, this.about)
      : mayFetch = onWifi,
        _here = File('$_dir/$folder/sound').existsSync();

  /// One of a test's own.
  @visibleForTesting
  SiteRecording.forTests(this.id, this._dir, this.about,
      {this.decode = decodeOnPlatform, this.ear, this.mayFetch = _yes})
      : _here = File('$_dir/$folder/sound').existsSync();

  static Future<bool> _yes() async => true;

  static const noteName = 'recording.json';

  /// Its sound, and what was heard in it: this phone's own, never backed up
  /// (keptInBooks in backup.dart).
  static const folder = 'recording';

  final String id;
  final String _dir;
  ArticleRecording about;
  GrowingDecoder decode = decodeOnPlatform;

  /// Whether it may be fetched without being asked for by name: on Wi-Fi.
  final Future<bool> Function() mayFetch;

  /// Hears in place of the model, in tests.
  List<HeardWord> Function(Float32List pcm)? ear;

  File get sound => File('$_dir/$folder/sound');
  File get _part => File('${sound.path}.part');
  File get _heard => File('$_dir/$folder/heard.json');

  bool _here;

  /// Whether all of it is on the phone.
  bool get here => _here;

  int get bytes {
    try {
      return sound.lengthSync();
    } on FileSystemException {
      return 0;
    }
  }

  bool _fetching = false;
  bool _cancelled = false;

  /// Asked for again after it was stopped, before that had come to an end:
  /// the site may keep it waiting for a while.
  bool _anew = false;

  /// Whether its article has gone, or has another by now: nothing more is
  /// fetched into its folder.
  bool _gone = false;

  /// How much of its sound can be read already, and of how much (0: the site
  /// does not say).
  int _have = 0;
  int _whole = 0;

  /// Whether some of what it takes is still to be fetched.
  Future<bool> get wanting async => !_here || (ear == null && !EarModel.instance.here && !await _wasHeard());

  /// Whether Android held it back, to go on when the app is next in front.
  bool _heldBack = false;

  void _hold() {
    _heldBack = _fetching;
    if (_fetching) _cancelled = true;
  }

  void _goOn() {
    if (_heldBack) {
      _heldBack = false;
      unawaited(fetch());
    } else if (_listener != null) {
      _begin();
    } else {
      LongJobs.instance.end(_job);
    }
  }

  /// Tried again after what went wrong.
  void again() {
    _problem = null;
    notifyListeners();
  }

  /// Whether it is on its way, how far, and what of it.
  bool get fetching => _fetching && !_cancelled;
  double? get progress => _progress;
  String get phase => _phase;
  double? _progress;
  String _phase = '';

  /// Why it cannot be had, or read.
  String? get problem => _problem;
  String? _problem;

  /// Whether that is only that there is no Wi-Fi.
  bool get waitsForWifi => _problem == _noWifi;
  static const _noWifi = "The site's own recording waits for Wi-Fi.";

  /// Whether that may be over by the next time.
  bool _passing = false;
  DateTime _leftAt = DateTime(0);

  /// Whether its article is left to the voice, asked for each sentence. What
  /// may be over by now is tried again once nobody has asked for a while: at
  /// another Play, not in the midst of the voice's reading.
  bool leftToVoice() {
    if (_problem == null) return false;
    final last = _leftAt;
    _leftAt = DateTime.now();
    if (!_passing || _leftAt.difference(last) < const Duration(minutes: 3)) return true;
    _problem = null;
    return false;
  }

  /// How much of it has been listened to, 0 to 1; null while nobody does.
  double? get listened => _listener == null ? null : _share;
  double _share = 0;

  /// What was found, once there is something.
  Following? get following => _following;
  Following? _following;

  String get _job => 'recording:$id';

  void _changed() {
    if (_fetching || _listener != null) {
      final share = _fetching ? _progress : _share;
      LongJobs.instance.update(
        _job,
        title: _fetching ? KeepAliveKind.recording.title : "Lining up an article's text",
        done: share == null ? 0 : (share * 100).round(),
        total: share == null ? 0 : 100,
      );
    }
    notifyListeners();
  }

  void _begin() => LongJobs.instance.begin(
        KeepAliveJob(key: _job, kind: KeepAliveKind.recording, onStop: stop, onHold: _hold, onGoOn: _goOn),
        hint: false,
      );

  /// Fetches what listens to it, when that is not here yet, and then it: it
  /// can be played as it comes. It says itself what went wrong.
  Future<void> fetch() async {
    if (_gone) return;
    if (_fetching) {
      if (!_cancelled) return;
      _anew = true;
      _problem = null;
      return _changed();
    }
    _fetching = true;
    _cancelled = _anew = false;
    _problem = null;
    _progress = null;
    _have = _whole = 0;
    _phase = 'Asking the site';
    _begin();
    _changed();
    try {
      // First, as nothing is played without it.
      if (ear == null && !EarModel.instance.here && !await _wasHeard()) {
        await EarModel.instance.fetch(
          onProgress: (done) => _went('Fetching what lines up the text', done),
          cancelled: () => _cancelled,
        );
      }
      if (!_here) {
        await _fetchSound();
        await _measure();
        _here = true;
      }
    } on FetchCancelled {
      // What came is kept, for the next time.
    } on Object catch (e) {
      if (!_cancelled) _fail(_said(e), passing: _mayPass(e));
    } finally {
      _fetching = false;
      _progress = null;
      if (_listener == null) LongJobs.instance.end(_job);
      if (_anew) unawaited(fetch());
      _changed();
      _wake();
    }
  }

  static bool _mayPass(Object e) => switch (e) {
        RecordingProblem(:final passing) => passing,
        TimeoutException() => true,
        FileSystemException() => false,
        _ => e is IOException,
      };

  Future<void> _fetchSound() async {
    var url = await _address();
    Future<void> get() => fetchInto(
          url,
          sound,
          page: about.fromPage,
          onProgress: (got, total) {
            _have = got;
            _whole = total ?? 0;
            _went('Fetching the recording', total == null ? null : got / total);
            _wake();
          },
          cancelled: () => _cancelled,
        );
    var asked = false;
    for (var waits = 0;;) {
      final before = _have;
      try {
        return await get();
      } on RecordingProblem {
        // Its address may be another by now, where a service says it.
        if (asked || about.ask == null || about.url == null) rethrow;
        asked = true;
        url = await _address(anew: true);
      } on Object catch (e) {
        // Out of reach for a moment, and somebody may be listening to what
        // came: it goes on from there by itself, a few times.
        if (_have > before) waits = 0;
        if (_cancelled || !_mayPass(e) || waits >= retries.length) rethrow;
        await Future<void>.delayed(retries[waits++]);
        if (_cancelled) throw const FetchCancelled();
      }
    }
  }

  /// How long it waits before it goes on, each time the connection is lost.
  @visibleForTesting
  static List<Duration> retries = const [Duration(seconds: 1), Duration(seconds: 4), Duration(seconds: 15)];

  /// All of it has come: how long it is, is known and no guess.
  Future<void> _measure() async {
    try {
      final d = await decode(path: sound.path, offset: 0, length: bytes, beginUs: 0, endUs: 500000);
      if (d.durationUs <= 0) return;
      final seconds = _length = d.durationUs / 1e6;
      _listener?.measured(seconds);
    } on Object {
      // It is as long as it was thought to be.
    }
  }

  var _shownAt = -1;

  void _went(String phase, double? done) {
    final hundredth = done == null ? -1 : (done * 100).floor();
    if (phase == _phase && hundredth == _shownAt) return;
    _shownAt = hundredth;
    _phase = phase;
    _progress = done;
    _changed();
  }

  Future<Uri> _address({bool anew = false}) async {
    if (about.url case final url? when !anew) return url;
    final said = await Net.instance.request('${about.ask}',
        headers: {'Accept': 'application/json'}, timeout: const Duration(seconds: 15), maxBytes: 1 << 20);
    final url = said.ok ? soundSaidBy(jsonDecode(said.text('utf-8'))) : null;
    if (url == null) throw const RecordingProblem('The site has no recording of it ready.');
    about = about.at(url);
    return url;
  }

  /// Stops fetching it, or listening to it. What came of it stays.
  void stop() {
    if (_fetching || _listener != null) _fail('Stopped. Choose it again to go on.');
    _changed();
  }

  DateTime _usedAt = DateTime(0);

  /// Whether somebody listened to it a moment ago.
  bool get _heardLately => DateTime.now().difference(_usedAt) < const Duration(minutes: 2);

  /// Takes its sound off the phone, and what was heard in it. It can be
  /// fetched again.
  Future<void> remove() async {
    _close();
    _here = false;
    _have = _whole = 0;
    _length = null;
    _following = null;
    _layout = null;
    _sentences = null;
    _problem = null;
    final dir = Directory('$_dir/$folder');
    if (await dir.exists()) await dir.delete(recursive: true);
    notifyListeners();
  }

  void _close() {
    _cancelled = true;
    _anew = false;
    _listener?.stop();
    _listener = null;
    LongJobs.instance.end(_job);
    _wake();
  }

  /// Whether all of it was listened to before.
  Future<bool> _wasHeard() => _allHeard(_heard.path);

  static Future<bool> _allHeard(String path) => Isolate.run(() async {
        try {
          return !((jsonDecode(await File(path).readAsString()) as Map)['turns'] as List).contains(0);
        } on Object {
          return false;
        }
      });

  // ——— Listening ———

  _Listener? _listener;
  ReadingLayout? _layout;
  List<String>? _sentences;
  var _waiting = 0;
  Completer<void>? _news;

  void _wake() {
    final news = _news;
    _news = null;
    news?.complete();
  }

  void _fail(String problem, {bool passing = false}) {
    _problem = problem;
    _passing = passing;
    _leftAt = DateTime.now();
    _cancelled = true;
    _anew = false;
    _listener?.stop();
    _listener = null;
    LongJobs.instance.end(_job);
    _wake();
  }

  /// What was found of [layout]'s sentences; null when it is of others.
  Following? followingOf(ReadingLayout layout) => _isOf(layout) ? _following : null;

  bool _isOf(ReadingLayout layout) {
    if (identical(layout, _layout)) return true;
    final had = _sentences;
    if (had == null || had.length != layout.units.length) return false;
    for (var i = 0; i < had.length; i++) {
      if (had[i] != layout.units[i].text) return false;
    }
    // The same words cut otherwise.
    _layout = layout;
    return true;
  }

  /// Once it is known where sentence [unit] of [layout] is, what is known;
  /// null when [stale] says nobody waits for it any more. The listening
  /// begins here, where that sentence should be.
  Future<Following?> settled(ReadingLayout layout, int unit, {bool Function()? stale}) async {
    _usedAt = DateTime.now();
    final known = _problem == null && _isOf(layout) ? _following : null;
    if (known != null && (known.known[unit] || known.all)) return known;
    // Someone waits to hear it: a summary being written stands still.
    final over = VoiceFirst.begin();
    try {
      return await _settled(layout, unit, stale);
    } finally {
      over();
    }
  }

  Future<Following?> _settled(ReadingLayout layout, int unit, bool Function()? stale) async {
    while (_problem == null && (!_isOf(layout) || (_listener == null && !(_following?.all ?? false) && !_knows(unit)))) {
      if (stale?.call() ?? false) return null;
      if (_gone) throw const RecordingProblem('The article has no recording any more.');
      if (!_fetching && await wanting) {
        if (_fetching) continue;
        if (await mayFetch()) {
          unawaited(fetch());
        } else {
          _fail(_noWifi, passing: true);
          notifyListeners();
        }
        continue;
      }
      if (_fetching && _have == 0) {
        await (_news ??= Completer<void>()).future;
        continue;
      }
      try {
        await (_starting ??= _listen(layout, unit).whenComplete(() => _starting = null));
      } on Object catch (e) {
        debugPrint('Anagnost: a recording could not be listened to: $e');
        // Its fetching may have said why already.
        if (_problem == null) _fail(_said(e));
        notifyListeners();
      }
    }
    _listener?.want(unit);
    _waiting++;
    // Sound held back (see _sound) is wanted now; and one that waited for
    // another sentence sees that nobody does any more.
    _wake();
    try {
      while (true) {
        if (stale?.call() ?? false) return null;
        if (_problem case final problem?) throw RecordingProblem(problem);
        final now = _isOf(layout) ? _following : null;
        if (now != null && (now.known[unit] || now.all)) return now;
        if (_listener == null) throw const RecordingProblem('The recording could not be lined up with the text.');
        await (_news ??= Completer<void>()).future;
      }
    } finally {
      _waiting--;
    }
  }

  Future<void>? _starting;

  bool _knows(int unit) {
    final f = _following;
    return f != null && unit < f.known.length && f.known[unit];
  }

  Future<void> _listen(ReadingLayout layout, int unit) async {
    _listener?.stop();
    _listener = null;
    if (!_isOf(layout)) _following = null;
    _layout = layout;
    final sentences = _sentences = [for (final u in layout.units) u.text];
    _share = 0;
    final seconds = await _seconds();
    final heard = await _wasHeard();
    final files = ear != null || heard ? null : EarModel.instance;
    if (files != null && !files.here) {
      throw const RecordingProblem(
          'What lines up the text is not on the phone. Choose the recording again to fetch it.');
    }
    // Taken off the phone, or another text asked for, meanwhile.
    if (!identical(sentences, _sentences) || _problem != null || _gone) return;
    _begin();
    final listener = _listener = _Listener(
      onSound: _sound,
      onNews: (said) {
        _following = said.following;
        _share = said.share;
        if (said.done) {
          _listener = null;
          if (!_fetching) LongJobs.instance.end(_job);
        }
        _changed();
        _wake();
      },
      onEnd: (why) {
        debugPrint('Anagnost: listening to a recording ended: $why');
        _fail('The recording could not be lined up with the text on this phone.');
        notifyListeners();
      },
    );
    await listener.begin((
      heard: _heard.path,
      files: files?.files,
      ear: ear,
      language: layout.book.metadata.language,
      sentences: sentences,
      // It may have been measured since.
      seconds: _length ?? seconds,
      wanted: unit,
    ));
  }

  double? _length;

  /// How long it is: near enough, while the rest of it is on its way.
  Future<double> _seconds() async {
    while (true) {
      if (_length case final length?) return length;
      final whole = _here;
      final d = await _clip(0, 500000);
      var seconds = d.durationUs > 0 ? d.durationUs / 1e6 : about.seconds;
      // The site may know better than its first few seconds tell.
      if (about.seconds case final said? when !whole && seconds != null && (seconds - said).abs() < said * .3) {
        seconds = said;
      }
      if (seconds != null && seconds >= 1) return _length ??= seconds;
      if (whole) throw const RecordingProblem('The recording could not be read on this phone.');
      if (!_here) await (_news ??= Completer<void>()).future;
    }
  }

  /// The sound from one time to another (and a little either side), once
  /// that much of it has come.
  Future<DecodedAudio> _clip(int beginUs, int endUs) async {
    var need = 0;
    while (true) {
      if (_here) return decode(path: sound.path, offset: 0, length: bytes, beginUs: beginUs, endUs: endUs);
      if (!_fetching) throw RecordingProblem(_problem ?? 'The recording is not on the phone.');
      final have = _have, length = _length;
      final about = length == null ? 0 : (_whole * (endUs / 1e6 / length)).round();
      // Where it ends is only sure once it has.
      final last = length != null && endUs / 1e6 > length - 1;
      if (!last && have >= math.max(need, about + _spare)) {
        try {
          final d = await decode(path: _part.path, offset: 0, length: have, beginUs: beginUs, endUs: endUs, whole: _whole);
          final frames = d.pcm.lengthInBytes ~/ (2 * math.max(1, d.channels));
          if (d.firstUs + frames * 1e6 / d.sampleRate >= endUs - 40000) return d;
        } on Object {
          // Too little of it yet to make sound of; or the rest has just come.
        }
        need = have + math.max(4 * _spare, have ~/ 8);
        if (_here || !_fetching || _have >= need) continue;
      }
      await (_news ??= Completer<void>()).future;
    }
  }

  static const _spare = 32 << 10;

  /// [_clip] for the player (a [NarrationDecoder]): a guess at how long the
  /// recording is, is no use to it.
  Future<DecodedAudio> play({
    required String path,
    required int offset,
    required int length,
    required int beginUs,
    required int endUs,
  }) async {
    final whole = _here;
    final d = await _clip(beginUs, endUs);
    return whole
        ? d
        : (pcm: d.pcm, channels: d.channels, sampleRate: d.sampleRate, firstUs: d.firstUs, durationUs: -1);
  }

  /// The sound from one second to another, for the listener: not while the
  /// phone makes speech for someone, unless they wait for this.
  Future<DecodedAudio> _sound(double from, double to) async {
    while (VoiceFirst.making.value && _waiting == 0 && _listener != null) {
      final free = Completer<void>();
      void look() {
        if (!VoiceFirst.making.value && !free.isCompleted) free.complete();
      }

      VoiceFirst.making.addListener(look);
      await Future.any([
        free.future,
        (_news ??= Completer<void>()).future,
        Future<void>.delayed(const Duration(seconds: 5)),
      ]);
      VoiceFirst.making.removeListener(look);
    }
    return _clip((from * 1e6).round(), (to * 1e6).round());
  }
}

typedef _Task = ({
  String heard,
  EarFiles? files,
  List<HeardWord> Function(Float32List pcm)? ear,
  String? language,
  List<String> sentences,
  double seconds,
  int wanted,
});

typedef _News = ({Following following, double share, bool done});
typedef _Ask = ({int number, double from, double to});
typedef _Answer = ({int number, TransferableTypedData? pcm, int channels, int sampleRate, int firstUs, String? problem});

/// Listens to a recording on an isolate of its own.
class _Listener {
  _Listener({required this.onSound, required this.onNews, required this.onEnd});

  final Future<DecodedAudio> Function(double from, double to) onSound;
  final void Function(_News news) onNews;
  final void Function(Object why) onEnd;

  final _inbox = ReceivePort();
  SendPort? _to;
  var _over = false;
  int? _want;
  double? _measured;

  Future<void> begin(_Task task) async {
    _inbox.listen((m) {
      if (_over) return;
      switch (m) {
        case final SendPort to:
          _to = to;
          if (_want case final want?) to.send(want);
          if (_measured case final seconds?) to.send(seconds);
        case final _Ask ask:
          unawaited(_answer(ask));
        case final _News news:
          if (news.done) _close();
          onNews(news);
        case [final Object why, ...]:
          _close();
          onEnd(why);
        case null:
          // It has ended without a word.
          _close();
          onEnd('it stopped');
      }
    });
    try {
      await Isolate.spawn(_hearOut, (_inbox.sendPort, task),
          onError: _inbox.sendPort, onExit: _inbox.sendPort, debugName: 'recording');
    } on Object catch (e) {
      if (_over) return;
      _close();
      onEnd(e);
    }
  }

  Future<void> _answer(_Ask ask) async {
    try {
      final d = await onSound(ask.from, ask.to);
      _to?.send((
        number: ask.number,
        pcm: TransferableTypedData.fromList([d.pcm]),
        channels: d.channels,
        sampleRate: d.sampleRate,
        firstUs: d.firstUs,
        problem: null,
      ));
    } on Object catch (e) {
      _to?.send((number: ask.number, pcm: null, channels: 1, sampleRate: 1, firstUs: 0, problem: '$e'));
    }
  }

  void want(int unit) {
    _want = unit;
    _to?.send(unit);
  }

  /// All of the recording has come, and is [seconds] long.
  void measured(double seconds) {
    _measured = seconds;
    _to?.send(seconds);
  }

  void stop() {
    if (_over) return;
    _to?.send(null);
    _close();
  }

  void _close() {
    _over = true;
    _inbox.close();
  }
}

Future<void> _hearOut((SendPort, _Task) job) async {
  final (out, task) = job;
  final inbox = ReceivePort();
  final asked = <int, Completer<_Answer>>{};
  RecordingMatch? match;
  var wanted = task.wanted;
  var stopped = false;
  double? measured;
  inbox.listen((m) {
    switch (m) {
      case final double seconds:
        measured = seconds;
      case final int unit:
        wanted = unit;
        match?.wanted = unit;
      case final _Answer answer:
        asked.remove(answer.number)?.complete(answer);
      case null:
        stopped = true;
        for (final a in asked.values) {
          a.completeError(const FetchCancelled());
        }
        asked.clear();
    }
  });
  out.send(inbox.sendPort);

  var number = 0;
  Future<Float32List> sound(double from, double to) async {
    if (stopped) throw const FetchCancelled();
    final n = number++;
    final answer = asked[n] = Completer<_Answer>();
    out.send((number: n, from: from, to: to));
    final got = await answer.future;
    final pcm = got.pcm;
    if (pcm == null) throw StateError(got.problem ?? 'no sound');
    return monoAt(
      (
        pcm: pcm.materialize().asUint8List(),
        channels: got.channels,
        sampleRate: got.sampleRate,
        firstUs: got.firstUs,
        durationUs: -1,
      ),
      (from * 1e6).round(),
      (to * 1e6).round(),
      earRate,
    );
  }

  final file = File(task.heard);
  Heard? before;
  try {
    before = Heard.fromJson(jsonDecode(await file.readAsString()), task.seconds);
  } on Object {
    // Nothing heard yet.
  }
  var heard = before ?? Heard(task.seconds);
  Future<void> keep() async {
    if (stopped) return;
    await writeSafely(file, jsonEncode(heard.toJson()));
  }

  SpeechEar? model;
  try {
    var language = heard.words.isEmpty;
    if (task.files case final files? when !heard.all) {
      // Half the phone's processors: the screen and the player go on.
      final threads = math.max(2, math.min(4, Platform.numberOfProcessors ~/ 2));
      model = SpeechEar.open(files, language: task.language, threads: threads);
    }
    final text = SpokenText(task.sentences);
    RecordingMatch matched() => match = RecordingMatch(
          text: text,
          heard: heard,
          sound: sound,
          hear: (pcm) {
            if (task.ear case final ear?) return ear(pcm);
            final ear = model;
            if (ear == null) throw StateError('nothing to listen with');
            // The page may not say what is spoken, or say it wrong.
            if (language && ear.settleLanguage(pcm)) language = false;
            return ear.hear(pcm);
          },
        )..wanted = wanted;
    var at = matched();
    void tell() => out.send((following: at.following, share: heard.share, done: at.done));
    if (at.done || heard.share > 0) tell();
    for (var turn = 1; !at.done; turn++) {
      await at.step(early: (now) => out.send((following: now, share: heard.share, done: false)));
      if (stopped) break;
      if (measured case final seconds? when seconds != heard.seconds) {
        heard = heard.at(seconds);
        at = matched();
      }
      if (at.done || turn % 8 == 0) await keep();
      tell();
    }
  } on FetchCancelled {
    // Asked to stop.
  } finally {
    model?.close();
    inbox.close();
  }
}

/// An article read in its site's recording, for its scheduler and for saving
/// it as audio (as [BookNarrationReader] is for a book with its own): each
/// sentence from where it begins to where the next one does, so nothing of
/// the recording is lost between them, and what it leaves out passed over.
class ArticleNarration implements BookNarration {
  ArticleNarration({required this.recordingOf, required this.layout, required this.chosen, this.onWait});

  /// Asked each time: one may be found while the article is open.
  final SiteRecording? Function() recordingOf;
  final ReadingLayout Function() layout;

  /// Whether the article is to be read in it.
  final bool Function() chosen;

  /// Told what is waited for, when that takes long.
  final void Function(String what)? onWait;

  static const _long = Duration(seconds: 4);

  (SiteRecording, NarrationSound)? _sound;

  NarrationSound _soundOf(SiteRecording r) {
    if (_sound case (final of, final sound) when identical(of, r)) return sound;
    final sound = NarrationSound(
      decode: r.play,
      // It knows itself where it is read from.
      sourceOf: (_) async => (path: '', offset: 0, length: 0),
    );
    _sound = (r, sound);
    return sound;
  }

  @override
  NarrationRole at(int unit) {
    final r = recordingOf();
    if (r == null || !chosen() || r.leftToVoice()) return NarrationRole.voiced;
    final known = r.followingOf(layout());
    if (known == null || unit < 0 || unit >= known.known.length || !known.known[unit]) return NarrationRole.recorded;
    return known.stretches[unit] == null ? NarrationRole.passed : NarrationRole.recorded;
  }

  @override
  Future<RenderedSpeech?> make(
    int unit, {
    required PipelineSettings settings,
    required int pauseAfterMs,
    double? levelDb,
    bool Function()? stale,
  }) async {
    final r = recordingOf();
    if (r == null) throw const RecordingProblem('The article has no recording any more.');
    final say = r.here
        ? null
        : Timer(_long, () {
            if (!r.fetching) return;
            onWait?.call(EarModel.instance.here
                ? "The site's own recording is on its way."
                : 'This first time, ${EarModel.size} come before the recording: what finds its place in the text.');
          });
    final Following? following;
    try {
      following = await r.settled(layout(), unit, stale: stale);
    } finally {
      say?.cancel();
    }
    if (following == null || (stale?.call() ?? false)) return null;
    final at = following.stretches[unit];
    // Not read out in it: nothing, and on to the next.
    final audio = at == null ? Float32List(0) : await _soundOf(r).audio(0, at.from, at.to, stale);
    if (audio == null || (stale?.call() ?? false)) return null;
    final words = at == null ? null : following.words[unit];
    int frame(int ms) => ((ms - at!.from) * narrationRate / 1000).round().clamp(0, audio.length);
    return _render((
      parts: [audio],
      settings: settings,
      levelDb: levelDb,
      pauseMs: 0,
      timings: [
        if (words != null)
          for (var i = 0; i < words.length; i += 3)
            {
              'cs': words[i],
              'ce': words[i + 1],
              'fs': frame(words[i + 2]),
              'fe': i + 5 < words.length ? frame(words[i + 5]) : audio.length,
              'src': WordTimingSource.aligned.name,
            },
      ],
    ));
  }

  @override
  String get unplayed => switch (recordingOf()?.problem) {
        final problem? => '$problem The voice reads meanwhile.',
        null => 'Part of the recording could not be played on this phone, so the voice reads it.',
      };

  /// [renderNarrated] on another isolate; static, so it takes nothing of
  /// this one there.
  static Future<RenderedSpeech> _render(
    ({
      List<Float32List> parts,
      PipelineSettings settings,
      double? levelDb,
      int pauseMs,
      List<Map<String, Object?>> timings,
    }) job,
  ) =>
      Isolate.run(() => renderNarrated(job));
}
