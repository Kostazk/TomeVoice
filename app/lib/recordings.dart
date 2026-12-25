// An article heard in the recording its own site made of it
// (article_recording.dart): fetched once, when the reader asks for it, and
// kept with the article; listened to on the phone to find where each
// sentence of the text is in it (recording_match.dart); and then played as a
// book's own narration is, a sentence at a time, at any speed.
//
// It can be played as soon as the first sentences are found, seconds after
// it is here: the listening goes on ahead of it, and first where the reader
// is.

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
  const RecordingProblem(this.message);
  final String message;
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
/// it, and the next goes on from there. [bytes] and [hash]: what it must be,
/// when that is known. [page]: the one it was found on, whose site is named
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
      final total = resumed
          ? int.tryParse(got.headers.value(HttpHeaders.contentRangeHeader)?.split('/').last.trim() ?? '')
          : (got.contentLength > 0 ? got.contentLength : null);
      final other = resumed && total != before;
      if ((got.statusCode == HttpStatus.requestedRangeNotSatisfiable || other) && attempt == 0) {
        unawaited(got.drain<void>().catchError((Object _) {}));
        await startOver();
        continue;
      }
      if (got.statusCode != HttpStatus.ok && !resumed) {
        unawaited(got.drain<void>().catchError((Object _) {}));
        throw RecordingProblem(const {401, 403, 404, 410}.contains(got.statusCode)
            ? 'The site no longer gives that recording. “Get it again from the site” looks for it anew.'
            : 'The site did not give the recording just now (${got.statusCode}). Try again later.');
      }
      if (got.headers.contentType?.subType == 'html') {
        throw const RecordingProblem('The site gave a page in place of the recording.');
      }
      if ((total ?? 0) > most) throw const RecordingProblem('That recording is too big to keep on the phone.');
      if (bytes == null && total != null) await whole.writeAsString('$total');
      var at = resumed ? have : 0;
      final sink = part.openWrite(mode: resumed ? FileMode.append : FileMode.write);
      try {
        await for (final chunk in got.timeout(stall)) {
          if (cancelled()) throw const FetchCancelled();
          at += chunk.length;
          if (at > (bytes ?? most)) throw const RecordingProblem('That recording is too big to keep on the phone.');
          sink.add(chunk);
          onProgress(at, total ?? bytes);
        }
      } finally {
        await sink.close();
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

  /// The one of article [id], once its article has been opened.
  SiteRecording? operator [](String id) => _open[id]?.recording;

  /// Notes that article [id]'s page has the recording [about], or has none:
  /// one that is on the phone already stays. Whether anything changed.
  Future<bool> note(String id, String dir, ArticleRecording? about) async {
    final had = of(id, dir);
    final note = File('$dir/${SiteRecording.noteName}');
    if (about == null) {
      if (had == null || had.here) return false;
      forget(id);
      if (await note.exists()) await note.delete();
      return true;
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
    if (!await note.exists()) await writeSafely(note, jsonEncode(had.about.toJson()));
    forget(fresh);
    of(fresh, freshDir);
  }

  /// Article [id] has gone.
  void forget(String id) => _open.remove(id)?.recording?._close();
}

/// The recording of one article: on its site, on its way, or on the phone.
class SiteRecording extends ChangeNotifier {
  SiteRecording._(this.id, this._dir, this.about) : _here = File('$_dir/$folder/sound').existsSync();

  /// One of a test's own.
  @visibleForTesting
  SiteRecording.forTests(this.id, this._dir, this.about, {this.decode = decodeOnPlatform, this.ear})
      : _here = File('$_dir/$folder/sound').existsSync();

  static const noteName = 'recording.json';

  /// Its sound, and what was heard in it: this phone's own, never backed up
  /// (keptInBooks in backup.dart).
  static const folder = 'recording';

  final String id;
  final String _dir;
  ArticleRecording about;
  NarrationDecoder decode = decodeOnPlatform;

  /// Hears in place of the model, in tests.
  List<HeardWord> Function(Float32List pcm)? ear;

  File get sound => File('$_dir/$folder/sound');
  File get _heard => File('$_dir/$folder/heard.json');

  bool _here;

  /// Whether it is on the phone.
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

  /// Whether the article is to be read in it once it is here: not when
  /// another voice was picked meanwhile.
  bool wanted = false;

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
  bool get fetching => _fetching;
  double? get progress => _progress;
  String get phase => _phase;
  double? _progress;
  String _phase = '';

  /// Why it cannot be had, or read.
  String? get problem => _problem;
  String? _problem;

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

  /// Fetches it, and what listens to it when that is not here yet. Read in it
  /// from then on. It says itself what went wrong.
  Future<void> fetch() async {
    if (_fetching) return;
    _fetching = true;
    _cancelled = false;
    wanted = true;
    _problem = null;
    _progress = null;
    _phase = 'Asking the site';
    _begin();
    _changed();
    try {
      if (!_here) {
        var url = await _address();
        Future<void> get() => fetchInto(
              url,
              sound,
              page: about.fromPage,
              onProgress: (got, total) => _went('Fetching the recording', total == null ? null : got / total),
              cancelled: () => _cancelled,
            );
        try {
          await get();
        } on RecordingProblem {
          // Its address may be another by now, where a service says it.
          if (about.ask == null || about.url == null) rethrow;
          url = await _address(anew: true);
          await get();
        }
        _here = true;
      }
      if (await wanting) {
        await EarModel.instance.fetch(
          onProgress: (done) => _went('Fetching what lines up the text', done),
          cancelled: () => _cancelled,
        );
      }
      if (ListeningPrefs.loaded case final prefs? when wanted && !_cancelled) {
        prefs.narratedBooks.add(id);
        prefs.save();
      }
    } on FetchCancelled {
      // What came is kept, for the next time.
    } on Object catch (e) {
      _problem = _cancelled ? null : _said(e);
    } finally {
      _fetching = false;
      _progress = null;
      if (_listener == null) LongJobs.instance.end(_job);
      _changed();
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
    _cancelled = true;
    if (_listener != null) _fail('Stopped. Choose it again to go on.');
    _changed();
  }

  /// Takes its sound off the phone, and what was heard in it.
  Future<void> remove() async {
    _close();
    _here = false;
    _following = null;
    _layout = null;
    _sentences = null;
    _problem = null;
    if (ListeningPrefs.loaded case final prefs? when prefs.narratedBooks.remove(id)) prefs.save();
    final dir = Directory('$_dir/$folder');
    if (await dir.exists()) await dir.delete(recursive: true);
    notifyListeners();
  }

  void _close() {
    _cancelled = true;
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

  void _fail(String problem) {
    _problem = problem;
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
      if (!_here) throw const RecordingProblem('The recording is not on the phone.');
      try {
        await (_starting ??= _listen(layout, unit).whenComplete(() => _starting = null));
      } on Object catch (e) {
        debugPrint('Anagnost: a recording could not be listened to: $e');
        _fail(_said(e));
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
    _layout = layout;
    final sentences = _sentences = [for (final u in layout.units) u.text];
    _following = null;
    _share = 0;
    final seconds = await _seconds();
    final heard = await _wasHeard();
    final files = ear != null || heard ? null : EarModel.instance;
    if (files != null && !files.here) {
      throw const RecordingProblem(
          'What lines up the text is not on the phone. Choose the recording again to fetch it.');
    }
    // Taken off the phone, or another text asked for, meanwhile.
    if (!identical(sentences, _sentences) || _problem != null) return;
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
      seconds: seconds,
      wanted: unit,
    ));
  }

  double? _length;

  Future<double> _seconds() async {
    if (_length case final length?) return length;
    final d = await decode(path: sound.path, offset: 0, length: bytes, beginUs: 0, endUs: 500000);
    final seconds = d.durationUs > 0 ? d.durationUs / 1e6 : about.seconds;
    if (seconds == null || seconds < 1) {
      throw const RecordingProblem('The recording could not be read on this phone.');
    }
    return _length = seconds;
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
    return decode(
      path: sound.path,
      offset: 0,
      length: bytes,
      beginUs: (from * 1e6).round(),
      endUs: (to * 1e6).round(),
    );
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

  Future<void> begin(_Task task) async {
    _inbox.listen((m) {
      if (_over) return;
      switch (m) {
        case final SendPort to:
          _to = to;
          if (_want case final want?) to.send(want);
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
  inbox.listen((m) {
    switch (m) {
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
  final heard = before ?? Heard(task.seconds);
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
    final at = match = RecordingMatch(
      text: SpokenText(task.sentences),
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
    void tell() => out.send((following: at.following, share: heard.share, done: at.done));
    if (at.done || heard.share > 0) tell();
    for (var turn = 1; !at.done; turn++) {
      await at.step();
      if (stopped) break;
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
  ArticleNarration({required this.recordingOf, required this.layout, required this.chosen});

  /// Asked each time: one may be found while the article is open.
  final SiteRecording? Function() recordingOf;
  final ReadingLayout Function() layout;

  /// Whether the reader chose it for the article.
  final bool Function() chosen;

  (SiteRecording, NarrationSound)? _sound;

  NarrationSound _soundOf(SiteRecording r) {
    if (_sound case (final of, final sound) when identical(of, r)) return sound;
    final sound = NarrationSound(
      decode: r.decode,
      sourceOf: (_) async => (path: r.sound.path, offset: 0, length: r.bytes),
    );
    _sound = (r, sound);
    return sound;
  }

  @override
  NarrationRole at(int unit) {
    final r = recordingOf();
    if (r == null || !r.here || r.problem != null || !chosen()) return NarrationRole.voiced;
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
    if (r == null || !r.here) throw const RecordingProblem('The recording is not on the phone.');
    final following = await r.settled(layout(), unit, stale: stale);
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
