import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'keep_alive.dart';
import 'store_build.dart';
import 'voice_first.dart';

const localArticleBuild = bool.fromEnvironment('TV_LOCAL_AI') && !playBuild;
/// Only the path is sent to the verification isolate, never the download
/// client's sockets or the model controller.
Future<String> _fileDigest(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

/// Why a model's download ended before it was all here, in words. What came
/// is kept, and Download goes on from it.
String modelDownloadProblem(Object e) => switch (e) {
      StateError(:final message) => message,
      // No space left.
      FileSystemException(osError: OSError(errorCode: 28)) =>
        'The phone is full. Free some space, then press Download: it goes on from where it was.',
      IOException() => 'The download stopped. Check the connection, then press Download: it goes on from where it was.',
      _ => '$e',
    };

/// The optional models belong to the device, outside the backed-up library.
class LocalArticleModel extends ChangeNotifier {
  LocalArticleModel._({
    required this.name,
    required this.size,
    required this.bytes,
    required String file,
    required String hash,
    required String url,
  })  : _name = file,
        _hash = hash,
        _url = url;

  /// Writes summaries, titles and chapter names: a minute and more for each
  /// 2,000 words.
  static final summaries = LocalArticleModel._(
    name: 'Qwen3.5 4B',
    size: '2.74 GB',
    bytes: 2740937888,
    file: 'qwen35-4b.gguf',
    hash: '00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4',
    url: 'https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/'
        'e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q4_K_M.gguf',
  );

  /// Only picks tags, in seconds.
  static final tags = LocalArticleModel._(
    name: 'Qwen3.5 0.8B',
    size: '563 MB',
    bytes: 563036064,
    file: 'qwen35-08b.gguf',
    hash: '57d1997790d1744fba5b40a7317df71ea5e2acee28c47e78f0cce39c0703f8cf',
    url: 'https://huggingface.co/ggml-org/Qwen3.5-0.8B-GGUF/resolve/'
        '1c0b5292de5ccd62235595d1557c0d70d46c3d9d/Qwen3.5-0.8B-Q4_0.gguf',
  );

  final String name;

  /// [bytes] in words: what it takes on the phone.
  final String size;
  final int bytes;
  final String _name;
  final String _hash;
  final String _url;
  static const _channel = MethodChannel('tomevoice/tts');

  String? _native;
  File? _model;
  bool downloading = false;
  bool ready = false;
  double progress = 0;
  String? error;
  HttpClient? _downloadClient;

  /// Its reader paused the download, which is no error.
  bool _paused = false;

  Future<void> initialise() async {
    if (_model != null) return;
    if (!localArticleBuild || !Platform.isAndroid) {
      throw StateError('Local article metadata is unavailable.');
    }
    final paths = await _channel.invokeMapMethod<String, String>(
      'localArticlePaths',
    );
    if (paths == null) {
      throw StateError('The local model location is unavailable.');
    }
    final native = paths['native']!;
    final directory = Directory(paths['model']!);
    if (!await File('$native/libtomevoice_llama_server.so').exists()) {
      throw StateError('This build has no local article model runtime.');
    }
    await directory.create(recursive: true);
    _native = native;
    _model = File('${directory.path}/$_name');
    ready = await _model!.exists() && await _model!.length() == bytes;
    notifyListeners();
  }

  /// The completed file is only named after checking its pinned digest. A
  /// paused/interrupted download can resume; partial bytes are never loaded.
  Future<void> download() async {
    if (downloading || ready) return;
    downloading = true;
    _paused = false;
    progress = 0;
    error = null;
    // Gigabytes, over minutes: it goes on with the screen off.
    final keep = KeepAliveJob(key: 'model:$_name', kind: KeepAliveKind.model, text: name, onStop: pauseDownload);
    LongJobs.instance.begin(keep);
    var shown = -1;
    notifyListeners();
    try {
      await initialise();
      final file = _model!;
      final part = File('${file.path}.part');
      var have = await part.exists() ? await part.length() : 0;
      if (have > bytes) {
        await part.delete();
        have = 0;
      }
      if (have < bytes) {
        final client = HttpClient()..autoUncompress = false;
        _downloadClient = client;
        if (_paused) client.close(force: true);
        final req = await client.getUrl(Uri.parse(_url));
        if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
        final response = await req.close();
        if (response.statusCode == HttpStatus.ok) {
          have = 0;
        } else if (response.statusCode != HttpStatus.partialContent ||
            !(response.headers.value(HttpHeaders.contentRangeHeader) ?? '')
                .startsWith('bytes $have-')) {
          throw StateError(
            'Model download failed (HTTP ${response.statusCode}).',
          );
        }
        final sink = part.openWrite(
          mode: have == 0 ? FileMode.write : FileMode.append,
        );
        try {
          await sink.addStream(
            response.map((got) {
              have += got.length;
              final next = (have / bytes).clamp(0, 1).toDouble();
              if (next - progress >= 0.005 || next == 1) {
                progress = next;
                notifyListeners();
              }
              if ((next * 100).floor() case final percent when percent != shown) {
                shown = percent;
                LongJobs.instance.update(keep.key, done: percent, total: 100);
              }
              return got;
            }),
          );
        } finally {
          await sink.close();
        }
      }
      if (await part.length() != bytes) {
        throw StateError('The model download is incomplete.');
      }
      progress = 1;
      notifyListeners();
      final digest = await compute(_fileDigest, part.path);
      if (digest != _hash) {
        await part.delete();
        throw StateError(
          'The model did not match its published checksum. Download it again.',
        );
      }
      await part.rename(file.path);
      ready = true;
    } on Object catch (e) {
      error = _paused ? null : modelDownloadProblem(e);
    } finally {
      LongJobs.instance.end(keep.key, job: keep);
      _downloadClient?.close(force: true);
      _downloadClient = null;
      downloading = false;
      notifyListeners();
    }
  }

  void pauseDownload() {
    _paused = true;
    _downloadClient?.close(force: true);
  }

  Future<void> remove() async {
    if (downloading) return;
    final model = _model;
    if (model == null) return;
    for (final file in [model, File('${model.path}.part')]) {
      if (await file.exists()) await file.delete();
    }
    ready = false;
    progress = 0;
    error = null;
    notifyListeners();
  }

  Future<LocalArticleSession> open() async {
    await initialise();
    if (!ready) throw StateError('Download the article model first.');
    final session = LocalArticleSession._();
    try {
      await session._start(_native!, _model!.path);
      return session;
    } on Object {
      await session.close();
      rethrow;
    }
  }
}

/// The model went before it had answered, or never came up: the phone slept
/// over it, or closed it for its memory. Not the article's doing, which can
/// be read again (see ArticleMetadataJobs).
class LocalModelGone implements Exception {
  const LocalModelGone([this.message = 'The phone stopped the model before it had finished. Try again with TomeVoice open.']);
  final String message;

  @override
  String toString() => message;
}

/// [work], given up after [limit] of the app being awake. A clock runs on
/// while the phone keeps the app frozen, and would end, as it wakes, work
/// that was only paused; a chain of short waits counts one of them for all
/// of a sleep. Nor is time counted while [halted] says the work is held up.
Future<T> withinAwake<T>(
  Future<T> work,
  Duration limit, {
  Duration step = const Duration(seconds: 5),
  bool Function()? halted,
}) {
  final done = Completer<T>();
  var left = (limit.inMicroseconds / step.inMicroseconds).ceil();
  late Timer timer;
  void tick() {
    if (halted?.call() ?? false) {
      timer = Timer(step, tick);
    } else if (--left > 0) {
      timer = Timer(step, tick);
    } else if (!done.isCompleted) {
      done.completeError(TimeoutException('No answer in time', limit));
    }
  }

  timer = Timer(step, tick);
  work.then(
    (value) {
      timer.cancel();
      if (!done.isCompleted) done.complete(value);
    },
    onError: (Object e, StackTrace s) {
      timer.cancel();
      if (!done.isCompleted) done.completeError(e, s);
    },
  );
  return done.future;
}

/// What the article jobs ask: a model on the phone, or a test's own.
abstract interface class ArticleModelSession {
  Future<int> tokens(String text);
  Future<Map<String, dynamic>> complete(String system, String body, Map<String, Object?> schema, {int most});
  Future<void> close();
}

/// One private, short-lived inference process. The API key protects its
/// loopback endpoint from other apps, and nothing listens on the network.
class LocalArticleSession implements ArticleModelSession {
  LocalArticleSession._();
  Process? _process;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  late Uri _endpoint;
  late String _key;
  bool _exited = false;

  /// Stopped while speech is made for someone listening ([VoiceFirst]).
  bool _halted = false;

  void _giveWay() {
    final process = _process;
    final halt = VoiceFirst.making.value;
    if (process == null || _exited || halt == _halted || !Platform.isAndroid) return;
    if (process.kill(halt ? ProcessSignal.sigstop : ProcessSignal.sigcont)) _halted = halt;
  }

  Future<void> _start(String native, String model) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    _endpoint = Uri.parse('http://127.0.0.1:$port');
    final random = Random.secure();
    _key = List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final process = await Process.start(
      '$native/libtomevoice_llama_server.so',
      [
        '-m',
        model,
        '--host',
        '127.0.0.1',
        '--port',
        '$port',
        '--api-key',
        _key,
        '-c',
        '4096',
        '-t',
        '3',
        '-tb',
        '3',
        '-ngl',
        '0',
        '-np',
        '1',
        '--prio',
        '-1',
        '--poll',
        '0',
        '--cache-ram',
        '0',
        '--reasoning',
        'off',
        '--reasoning-budget',
        '0',
        '-b',
        '512',
        '-ub',
        '256',
        '--no-webui',
      ],
      environment: {'LD_LIBRARY_PATH': native},
      workingDirectory: native,
    );
    _process = process;
    putBehind(process.pid);
    VoiceFirst.making.addListener(_giveWay);
    _giveWay();
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    unawaited(
      process.exitCode.then((_) {
        _exited = true;
      }),
    );
    // Counted awake, as in [withinAwake].
    var waited = Duration.zero;
    while (waited < const Duration(minutes: 3) && !_exited) {
      final turn = Stopwatch()..start();
      try {
        final req = await _client.getUrl(_endpoint.resolve('/health'));
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_key');
        final response = await req.close().timeout(const Duration(seconds: 5));
        final status = response.statusCode;
        await response.drain<void>();
        if (status == HttpStatus.ok) {
          // Any thread of its own begun before it was put behind.
          putBehind(process.pid);
          return;
        }
      } on Object {
        // The server is still loading its weights.
      }
      await Future<void>.delayed(const Duration(milliseconds: 650));
      if (!_halted) waited += turn.elapsed < const Duration(seconds: 6) ? turn.elapsed : const Duration(seconds: 6);
    }
    throw const LocalModelGone('The local model could not start. Close other large apps and try again.');
  }

  Future<Map<String, dynamic>> _post(
    String route,
    Map<String, Object?> data,
  ) async {
    if (_exited) throw const LocalModelGone();
    final (int, String) answer;
    try {
      answer = await withinAwake(_send(route, data), const Duration(minutes: 10), halted: () => _halted);
    } on IOException {
      throw const LocalModelGone();
    } on TimeoutException {
      throw const LocalModelGone();
    }
    final (status, text) = answer;
    if (status != HttpStatus.ok) {
      throw StateError('Local inference failed (HTTP $status).');
    }
    return Map<String, dynamic>.from(jsonDecode(text) as Map);
  }

  Future<(int, String)> _send(String route, Map<String, Object?> data) async {
    final request = await _client.postUrl(_endpoint.resolve(route));
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_key');
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(data));
    final response = await request.close();
    return (response.statusCode, await response.transform(utf8.decoder).join());
  }

  @override
  Future<int> tokens(String text) async {
    final response = await _post('/tokenize', {'content': text});
    return (response['tokens'] as List).length;
  }

  @override
  Future<Map<String, dynamic>> complete(
    String system,
    String body,
    Map<String, Object?> schema, {
    int most = 384,
  }) async {
    final response = await _post('/v1/chat/completions', {
      'messages': [
        {'role': 'system', 'content': system},
        {'role': 'user', 'content': body},
      ],
      'max_tokens': most,
      'temperature': 0,
      'seed': 42,
      'stream': false,
      'cache_prompt': false,
      'chat_template_kwargs': {'enable_thinking': false},
      'reasoning_effort': 'none',
      'response_format': {'type': 'json_schema', 'schema': schema},
    });
    final choice = (response['choices'] as List).single as Map;
    if (choice['finish_reason'] != 'stop') {
      throw StateError('The model did not finish its answer.');
    }
    final message = choice['message'] as Map;
    return Map<String, dynamic>.from(
      jsonDecode(message['content'] as String) as Map,
    );
  }

  @override
  Future<void> close() async {
    _client.close(force: true);
    VoiceFirst.making.removeListener(_giveWay);
    final process = _process;
    _process = null;
    if (process != null && !_exited) {
      // Stopped, it would not hear that it is to end.
      if (_halted) process.kill(ProcessSignal.sigcont);
      process.kill();
      try {
        await process.exitCode.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
      }
    }
  }
}
