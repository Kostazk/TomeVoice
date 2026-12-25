// What is said in a recording, word by word, and when: OpenAI's smallest
// Whisper model, heard with the ONNX engine the natural voices already bring
// (sherpa-onnx's libonnxruntime.so), called straight through its C interface.
// It hears worse than its bigger brothers, and need not hear better: what it
// makes out is only laid over a text that is known (recording_match.dart).
//
// No Flutter here: it runs on an isolate of its own, and on a computer.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// A word heard, from [start] to [end] in seconds.
typedef HeardWord = ({String text, double start, double end});

/// The rate a recording is heard at.
const earRate = 16000;

/// How much of it is heard at once, in seconds.
const earSeconds = 30;

/// The languages the model knows, in its own order.
const _languages = 'en zh de es ru ko fr ja pt tr pl ca nl ar sv it id hi fi vi he uk el ms cs ro da hu ta no th ur hr bg lt la '
    'mi ml cy sk te fa lv bn sr az sl kn et mk br eu is hy ne mn bs kk sq sw gl mr pa si km sn yo so af oc ka be tg sd gu '
    'am yi lo uz fo ht ps tk nn mt sa lb my bo tl mg as tt haw ln ha ba jw su';

/// Whether [language] ("el", "en-GB") is one it knows.
bool earKnows(String? language) => _languageToken(language) != null;

int? _languageToken(String? language) {
  final code = language?.toLowerCase().split(RegExp('[-_]')).first;
  final at = code == null ? -1 : _languages.split(' ').indexOf(code);
  return at < 0 ? null : _firstLanguage + at;
}

const _end = 50257;
const _begin = 50258;
const _firstLanguage = 50259;
const _transcribe = 50359;
const _noTimes = 50363;
const _tokens = 51865;

/// Marks and noises it is not to write, from its own configuration.
const _never = [
  1, 2, 7, 8, 9, 10, 14, 25, 26, 27, 28, 29, 31, 58, 59, 60, 61, 62, 63, 90, 91, 92, 93, 359, 503, 522, 542, 873, 893, 902, //
  918, 922, 931, 1350, 1853, 1982, 2460, 2627, 3246, 3253, 3268, 3536, 3846, 3961, 4183, 4667, 6585, 6647, 7273, 9061, //
  9383, 10428, 10929, 11938, 12033, 12331, 12562, 13793, 14157, 14635, 15265, 15618, 16553, 16604, 18362, 18956, 20075, //
  21675, 22520, 26130, 26161, 26435, 28279, 29464, 31650, 32302, 32470, 36865, 42863, 47425, 49870, 50254,
];

/// The layers and heads whose attention follows the sound, from its own
/// configuration too.
const _followers = [(2, 2), (3, 0), (3, 2), (3, 3), (3, 4), (3, 5)];

const _layers = 4;
const _headsIn = 6;
const _headSize = 64;
const _frames = 1500;

/// Seconds a frame of what it attends to lasts.
const _frameSeconds = 0.02;

/// Its files, where they are.
typedef EarFiles = ({String encoder, String decoder, String words});

class SpeechEar {
  SpeechEar._(this._ort, this._encoder, this._decoder, this._words, this._prompt);

  final _Ort _ort;
  final Pointer<Void> _encoder;
  final Pointer<Void> _decoder;

  /// Token -> its bytes.
  final List<Uint8List?> _words;

  /// What it is told first: the language, and to write what is said in it.
  final List<int> _prompt;
  final _mel = _Mel();

  /// The model of [files], to hear [language] with [threads] of the
  /// processor's; [library] is the ONNX engine. Throws what cannot be loaded.
  factory SpeechEar.open(EarFiles files, {required String? language, int threads = 4, String library = 'libonnxruntime.so'}) {
    final ort = _Ort(library);
    try {
      return SpeechEar._(
        ort,
        ort.session(files.encoder, threads: threads),
        // A word at a time: more threads only wait for each other. Its table
        // of words is unpacked once, not again for every word (three times
        // as fast, for 160 MB more while it works).
        ort.session(files.decoder, threads: math.min(2, threads), unpacked: true),
        _readWords(File(files.words).readAsStringSync()),
        [_begin, _languageToken(language) ?? _firstLanguage, _transcribe, _noTimes],
      );
    } on Object {
      ort.close();
      rethrow;
    }
  }

  void close() => _ort.close();

  /// The language spoken in [pcm], when it is sure of one, is the one it
  /// hears from now on. Whether it is.
  bool settleLanguage(Float32List pcm) => _ort.within(() {
        final sound = math.min(pcm.length, earSeconds * earRate);
        final hidden = _ort.run(
          _encoder,
          {'input_features': _ort.floats(_mel.of(pcm, sound), const [1, 80, 3000])},
          const ['last_hidden_state'],
        ).single;
        final none = _ort.floats(Float32List(0), const [1, _headsIn, 0, _headSize]);
        final said = _ort.run(_decoder, {
          'input_ids': _ort.ints(const [_begin], const [1, 1]),
          'encoder_hidden_states': hidden,
          for (final name in _pastNames) name: none,
          'use_cache_branch': _ort.flag(false),
        }, const ['logits']);
        final of = _ort.view(said.single, _firstLanguage, _languages.split(' ').length);
        final most = of.reduce(math.max);
        final all = of.fold<double>(0, (n, v) => n + math.exp(v - most));
        if (1 / all < .8) return false;
        _prompt[1] = _firstLanguage + of.indexOf(most);
        return true;
      });

  /// The words of [pcm], at most [earSeconds] at [earRate], timed from its
  /// start. It may give up part of the way, and what it could not make out
  /// it may make up.
  List<HeardWord> hear(Float32List pcm) => _ort.within(() {
        final sound = math.min(pcm.length, earSeconds * earRate);
        if (sound < earRate ~/ 20) return const [];
        final frames = math.min(_frames, (sound / 320).floor());
        final hidden = _ort.run(
          _encoder,
          {'input_features': _ort.floats(_mel.of(pcm, sound), const [1, 80, 3000])},
          const ['last_hidden_state'],
        ).single;

        // What each token attended to: a row for each head that follows.
        final rows = <List<Float32List>>[];
        void attended(List<Pointer<Void>> outs, int first, int fed) {
          for (var n = 0; n < fed; n++) {
            rows.add([
              for (final (layer, head) in _followers)
                Float32List.fromList(
                    _ort.view(outs[first + layer - 2] /* only the last two are asked for */, (head * fed + n) * _frames, frames)),
            ]);
          }
        }

        const attention = ['cross_attentions.2', 'cross_attentions.3'];
        final none = _ort.floats(Float32List(0), const [1, _headsIn, 0, _headSize]);
        Map<String, Pointer<Void>> fed(List<int> ids, Map<String, Pointer<Void>>? past) => {
              'input_ids': _ort.ints(ids, [1, ids.length]),
              'encoder_hidden_states': hidden,
              for (final name in _pastNames) name: past?[name] ?? none,
              'use_cache_branch': _ort.flag(past != null),
            };
        var outs = _ort.run(_decoder, fed(_prompt, null), ['logits', ..._presentNames, ...attention]);
        attended(outs, 1 + _presentNames.length, _prompt.length);
        final past = {for (var i = 0; i < _pastNames.length; i++) _pastNames[i]: outs[1 + i]};

        final ids = <int>[];
        // More than anyone says in the time.
        final most = math.min(440, sound ~/ earRate * 16 + 20);
        var logits = _ort.view(outs.first, (_prompt.length - 1) * _tokens, _tokens);
        while (true) {
          final next = ids.length >= most || _circling(ids) ? _end : _best(logits, first: ids.isEmpty);
          if (ids.isEmpty && next == _end) return const [];
          final before = [for (final name in _selfNames) past[name]!];
          final step = _ort.run(_decoder, fed([next], past), ['logits', ..._presentSelfNames, ...attention]);
          attended(step, 1 + _presentSelfNames.length, 1);
          if (next == _end) break;
          ids.add(next);
          for (var i = 0; i < _selfNames.length; i++) {
            past[_selfNames[i]] = step[1 + i];
          }
          _ort.release([outs.first, ...before]);
          outs = step;
          logits = _ort.view(step.first, 0, _tokens);
        }
        _uncircle(ids, rows);
        return _timed(ids, rows, frames);
      });

  static final _selfNames = [
    for (var l = 0; l < _layers; l++)
      for (final k in const ['key', 'value']) 'past_key_values.$l.decoder.$k',
  ];
  static final _pastNames = [
    ..._selfNames,
    for (var l = 0; l < _layers; l++)
      for (final k in const ['key', 'value']) 'past_key_values.$l.encoder.$k',
  ];
  static final _presentSelfNames = [for (final n in _selfNames) n.replaceFirst('past_key_values', 'present')];
  static final _presentNames = [for (final n in _pastNames) n.replaceFirst('past_key_values', 'present')];

  static final _barred = () {
    final out = Uint8List(_begin);
    for (final t in _never) {
      out[t] = 1;
    }
    return out;
  }();

  static int _best(Float32List logits, {required bool first}) {
    var best = _end;
    var most = first ? double.negativeInfinity : logits[_end];
    for (var t = 0; t < _end; t++) {
      // 220 is a space: never the first of it.
      if (logits[t] > most && _barred[t] == 0 && !(first && t == 220)) {
        most = logits[t];
        best = t;
      }
    }
    return best;
  }

  /// Whether [ids] end in the same few again and again: it is lost.
  static bool _circling(List<int> ids) => _round(ids) > 0;

  static int _round(List<int> ids) {
    if (ids.length < 40) return 0;
    for (var k = 1; k <= 14; k++) {
      var same = true;
      for (var i = ids.length - 1; same && i >= ids.length - 3 * k; i--) {
        same = ids[i] == ids[i - k];
      }
      if (same) return k;
    }
    return 0;
  }

  /// [ids] without the rounds they ended in, but the first.
  static void _uncircle(List<int> ids, List<List<Float32List>> rows) {
    final k = _round(ids);
    if (k == 0) return;
    var keep = ids.length;
    while (keep > k && ids[keep - 1] == ids[keep - 1 - k]) {
      keep--;
    }
    rows.removeRange(4 + keep, 4 + ids.length);
    ids.length = keep;
  }

  /// When each word of [ids] was said: where the attention of its tokens
  /// lies, taken so that it only goes forward.
  List<HeardWord> _timed(List<int> ids, List<List<Float32List>> rows, int frames) {
    final tokens = rows.length;
    final cost = Float64List(ids.length * frames + frames);
    final smooth = List.generate(tokens, (_) => Float32List(frames));
    final near = Float32List(7);
    for (var h = 0; h < _followers.length; h++) {
      for (var n = 0; n < tokens; n++) {
        _median(rows[n][h], smooth[n], near);
      }
      for (var f = 0; f < frames; f++) {
        var sum = 0.0;
        for (var n = 0; n < tokens; n++) {
          sum += smooth[n][f];
        }
        final mean = sum / tokens;
        var spread = 0.0;
        for (var n = 0; n < tokens; n++) {
          final d = smooth[n][f] - mean;
          spread += d * d;
        }
        final by = math.sqrt(spread / tokens) + 1e-9;
        for (var n = _prompt.length; n < tokens; n++) {
          cost[(n - _prompt.length) * frames + f] -= (smooth[n][f] - mean) / by / _followers.length;
        }
      }
    }
    final at = _forward(cost, ids.length + 1, frames);
    final out = <HeardWord>[];
    var bytes = <int>[];
    var from = 0;
    void word(int to) {
      final text = utf8.decode(bytes, allowMalformed: true).trim();
      if (text.isNotEmpty) out.add((text: text, start: at[from] * _frameSeconds, end: at[to] * _frameSeconds));
      bytes = [];
      from = to;
    }

    for (var i = 0; i < ids.length; i++) {
      final said = _words[ids[i]] ?? Uint8List(0);
      if (i > 0 && said.isNotEmpty && said.first == 0x20) word(i);
      bytes.addAll(said);
    }
    word(ids.length);
    return out;
  }

  static void _median(Float32List from, Float32List to, Float32List near) {
    final last = from.length - 1;
    for (var f = 0; f <= last; f++) {
      for (var k = 0; k < 7; k++) {
        final v = from[(f + k - 3).clamp(0, last)];
        var j = k;
        while (j > 0 && near[j - 1] > v) {
          near[j] = near[j - 1];
          j--;
        }
        near[j] = v;
      }
      to[f] = near[3];
    }
  }

  /// The cheapest way through [cost] ([rows] by [frames]) that only goes
  /// forward, as the frame each row is reached at.
  static Int32List _forward(Float64List cost, int rows, int frames) {
    final way = Uint8List((rows + 1) * (frames + 1));
    var above = Float64List(frames + 1)..fillRange(1, frames + 1, double.infinity);
    var here = Float64List(frames + 1);
    for (var i = 1; i <= rows; i++) {
      here[0] = double.infinity;
      for (var j = 1; j <= frames; j++) {
        final both = above[j - 1], up = above[j], left = here[j - 1];
        var least = both;
        var by = 0;
        if (up < least) (least, by) = (up, 1);
        if (left < least) (least, by) = (left, 2);
        here[j] = least + cost[(i - 1) * frames + j - 1];
        way[i * (frames + 1) + j] = by;
      }
      (above, here) = (here, above);
    }
    final at = Int32List(rows);
    var i = rows, j = frames;
    while (i > 0 && j > 0) {
      at[i - 1] = j - 1;
      switch (way[i * (frames + 1) + j]) {
        case 0:
          i--;
          j--;
        case 1:
          i--;
        default:
          j--;
      }
    }
    return at;
  }

  /// Its list of tokens, each spelt in stand-ins for its bytes.
  static List<Uint8List?> _readWords(String json) {
    final stands = <int, int>{};
    var spare = 256;
    for (var b = 0; b < 256; b++) {
      final itself = (b >= 33 && b <= 126) || (b >= 161 && b <= 172) || (b >= 174 && b <= 255);
      stands[itself ? b : spare++] = b;
    }
    final out = List<Uint8List?>.filled(_begin, null);
    for (final MapEntry(:key, :value) in (jsonDecode(json) as Map).entries) {
      if (value is int && value >= 0 && value < _end) {
        out[value] = Uint8List.fromList([for (final c in (key as String).codeUnits) stands[c] ?? 0x20]);
      }
    }
    return out;
  }
}

/// How much there is of each of 80 pitches, a hundred times a second, as
/// Whisper was taught to hear it.
class _Mel {
  static const _size = 400;
  static const _hop = 160;
  static const _bins = 201;
  static const _count = 3000;
  static const _bands = 80;

  final _window = Float64List.fromList([for (var i = 0; i < _size; i++) 0.5 - 0.5 * math.cos(2 * math.pi * i / _size)]);
  final _cos = Float64List.fromList([for (var i = 0; i < _size; i++) math.cos(2 * math.pi * i / _size)]);
  final _sin = Float64List.fromList([for (var i = 0; i < _size; i++) math.sin(2 * math.pi * i / _size)]);

  /// Each band's first bin, and its share of that one and those after it.
  final _shares = _makeShares();

  static List<({int first, Float64List by})> _makeShares() {
    final step = 27 / math.log(6.4);
    double mel(double hz) => hz >= 1000 ? 15 + math.log(hz / 1000) * step : hz * 3 / 200;
    double hz(double mel) => mel >= 15 ? 1000 * math.exp((mel - 15) / step) : mel * 200 / 3;
    final top = mel(earRate / 2);
    final edges = [for (var i = 0; i < _bands + 2; i++) hz(top * i / (_bands + 1))];
    return [
      for (var b = 0; b < _bands; b++)
        () {
          final (lo, mid, hi) = (edges[b], edges[b + 1], edges[b + 2]);
          double share(int bin) {
            final f = bin * earRate / _size;
            return math.max(0.0, math.min((f - lo) / (mid - lo), (hi - f) / (hi - mid))) * 2 / (hi - lo);
          }

          final bins = [for (var k = 0; k < _bins; k++) if (share(k) > 0) k];
          if (bins.isEmpty) return (first: 0, by: Float64List(0));
          return (first: bins.first, by: Float64List.fromList([for (var k = bins.first; k <= bins.last; k++) share(k)]));
        }(),
    ];
  }

  // A buffer for each size the transform is halved to, and what goes in.
  final _parts = [for (var n = _size; n >= 25; n = n.isEven ? n ~/ 2 : 0) (re: Float64List(n), im: Float64List(n))];
  final _in = Float64List(_size);

  /// The first [length] of [pcm], silence after it.
  Float32List of(Float32List pcm, int length) {
    const whole = earSeconds * earRate;
    double at(int i) {
      // Beyond either end it is taken as in a mirror.
      final k = i < 0 ? -i : (i >= whole ? 2 * whole - 2 - i : i);
      return k < length ? pcm[k] : 0;
    }

    final out = Float32List(_bands * _count);
    final power = Float64List(_bins);
    var most = double.negativeInfinity;
    // Past the sound every frame is as silent as the next.
    final heard = math.min(_count, (length + _size) ~/ _hop + 1);
    const silence = -10.0;
    for (var f = 0; f < _count; f++) {
      if (f >= heard) {
        for (var b = 0; b < _bands; b++) {
          out[b * _count + f] = silence;
        }
        most = math.max(most, silence);
        continue;
      }
      final start = f * _hop - _size ~/ 2;
      for (var i = 0; i < _size; i++) {
        _in[i] = at(start + i) * _window[i];
      }
      _transform(0, 0, 1);
      final (:re, :im) = _parts.first;
      for (var k = 0; k < _bins; k++) {
        power[k] = re[k] * re[k] + im[k] * im[k];
      }
      for (var b = 0; b < _bands; b++) {
        final (:first, :by) = _shares[b];
        var sum = 0.0;
        for (var k = 0; k < by.length; k++) {
          sum += power[first + k] * by[k];
        }
        final v = math.log(math.max(sum, 1e-10)) / math.ln10;
        out[b * _count + f] = v;
        if (v > most) most = v;
      }
    }
    for (var i = 0; i < out.length; i++) {
      out[i] = (math.max(out[i], most - 8) + 4) / 4;
    }
    return out;
  }

  /// The Fourier transform of every [step]th of [_in] from [from], into the
  /// buffer [depth]: by halves, down to an odd size done outright.
  void _transform(int depth, int from, int step) {
    final (:re, :im) = _parts[depth];
    final n = re.length;
    if (n.isOdd) {
      for (var k = 0; k < n; k++) {
        var a = 0.0, b = 0.0;
        for (var i = 0; i < n; i++) {
          final turn = (k * i % n) * (_size ~/ n);
          final x = _in[from + i * step];
          a += x * _cos[turn];
          b -= x * _sin[turn];
        }
        re[k] = a;
        im[k] = b;
      }
      return;
    }
    final half = n ~/ 2;
    final (re: r, im: j) = _parts[depth + 1];
    _transform(depth + 1, from, step * 2);
    for (var k = 0; k < half; k++) {
      re[k] = r[k];
      im[k] = j[k];
    }
    _transform(depth + 1, from + step, step * 2);
    for (var k = 0; k < half; k++) {
      final turn = k * (_size ~/ n);
      final a = r[k] * _cos[turn] + j[k] * _sin[turn];
      final b = j[k] * _cos[turn] - r[k] * _sin[turn];
      re[k + half] = re[k] - a;
      im[k + half] = im[k] - b;
      re[k] += a;
      im[k] += b;
    }
  }
}

typedef _Status = Pointer<Void>;

/// As much of ONNX Runtime's C interface as is needed: functions by their
/// place in its table, which only ever grows at its end.
class _Ort {
  _Ort(String library) {
    final base = DynamicLibrary.open(library).lookupFunction<Pointer<Pointer<Void>> Function(), Pointer<Pointer<Void>> Function()>(
        'OrtGetApiBase')();
    final get = base.value.cast<NativeFunction<Pointer<Pointer<Void>> Function(Uint32)>>()
        .asFunction<Pointer<Pointer<Void>> Function(int)>();
    // Version 17 had all of these.
    _api = get(17);
    if (_api == nullptr) throw StateError('The speech engine is too old.');
    _message = _at(2).cast<NativeFunction<Pointer<Uint8> Function(_Status)>>().asFunction();
    _dropStatus = _release(93);
    _dropValue = _release(96);
    _run = _at(9)
        .cast<
            NativeFunction<
                _Status Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Uint8>>, Pointer<Pointer<Void>>, Size,
                    Pointer<Pointer<Uint8>>, Size, Pointer<Pointer<Void>>)>>()
        .asFunction();
    _data = _at(51).cast<NativeFunction<_Status Function(Pointer<Void>, Pointer<Pointer<Void>>)>>().asFunction();
    _tensor = _at(49)
        .cast<
            NativeFunction<
                _Status Function(
                    Pointer<Void>, Pointer<Void>, Size, Pointer<Int64>, Size, Int32, Pointer<Pointer<Void>>)>>()
        .asFunction();
    _env = _made((out) => _at(3)
        .cast<NativeFunction<_Status Function(Int32, Pointer<Uint8>, Pointer<Pointer<Void>>)>>()
        .asFunction<_Status Function(int, Pointer<Uint8>, Pointer<Pointer<Void>>)>()(3, _name('ear'), out));
    _memory = _made((out) => _at(69)
        .cast<NativeFunction<_Status Function(Int32, Int32, Pointer<Pointer<Void>>)>>()
        .asFunction<_Status Function(int, int, Pointer<Pointer<Void>>)>()(1, 0, out));
  }

  late final Pointer<Pointer<Void>> _api;
  late final Pointer<Uint8> Function(_Status) _message;
  late final void Function(Pointer<Void>) _dropStatus;
  late final void Function(Pointer<Void>) _dropValue;
  late final _Status Function(Pointer<Void>, Pointer<Void>, Pointer<Pointer<Uint8>>, Pointer<Pointer<Void>>, int,
      Pointer<Pointer<Uint8>>, int, Pointer<Pointer<Void>>) _run;
  late final _Status Function(Pointer<Void>, Pointer<Pointer<Void>>) _data;
  late final _Status Function(Pointer<Void>, Pointer<Void>, int, Pointer<Int64>, int, int, Pointer<Pointer<Void>>) _tensor;
  late final Pointer<Void> _env;
  late final Pointer<Void> _memory;
  final _options = <Pointer<Void>>[];
  final _sessions = <Pointer<Void>>[];

  /// Kept until it is closed: the names, asked for again and again.
  final _names = <String, Pointer<Uint8>>{};

  /// Of the [within] going on: let go of as it ends.
  final _values = <Pointer<Void>>{};
  final _held = <Pointer<Void>>[];

  static final _c = Platform.isWindows ? DynamicLibrary.open('ucrtbase.dll') : DynamicLibrary.open('libc.so');
  static final _malloc = _c.lookupFunction<Pointer<Void> Function(Size), Pointer<Void> Function(int)>('malloc');
  static final _free = _c.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free');

  static Pointer<Void> _take(int bytes) {
    final p = _malloc(math.max(bytes, 16));
    if (p == nullptr) throw const OutOfMemoryError();
    return p;
  }

  Pointer<Void> _at(int place) => (_api + place).value;

  void Function(Pointer<Void>) _release(int place) =>
      _at(place).cast<NativeFunction<Void Function(Pointer<Void>)>>().asFunction();

  Pointer<Uint8> _name(String s) => _names.putIfAbsent(s, () => _text(utf8.encode(s)));

  static Pointer<Uint8> _text(List<int> bytes) {
    final p = _take(bytes.length + 1).cast<Uint8>();
    p.asTypedList(bytes.length + 1)
      ..setAll(0, bytes)
      ..[bytes.length] = 0;
    return p;
  }

  void _check(_Status status) {
    if (status == nullptr) return;
    final said = _message(status);
    var n = 0;
    while (said[n] != 0 && n < 2000) {
      n++;
    }
    final message = utf8.decode(said.asTypedList(n), allowMalformed: true);
    _dropStatus(status);
    throw StateError('The speech engine: $message');
  }

  Pointer<Void> _made(_Status Function(Pointer<Pointer<Void>> out) make) {
    final out = _take(8).cast<Pointer<Void>>()..value = nullptr;
    try {
      _check(make(out));
      return out.value;
    } finally {
      _free(out.cast());
    }
  }

  Pointer<Void> _optionsFor(int threads, bool unpacked) {
    final options = _made((out) => _at(10)
        .cast<NativeFunction<_Status Function(Pointer<Pointer<Void>>)>>()
        .asFunction<_Status Function(Pointer<Pointer<Void>>)>()(out));
    _options.add(options);
    _check(_at(24)
        .cast<NativeFunction<_Status Function(Pointer<Void>, Int32)>>()
        .asFunction<_Status Function(Pointer<Void>, int)>()(options, threads));
    if (unpacked) {
      _check(_at(130)
          .cast<NativeFunction<_Status Function(Pointer<Void>, Pointer<Uint8>, Pointer<Uint8>)>>()
          .asFunction<_Status Function(Pointer<Void>, Pointer<Uint8>, Pointer<Uint8>)>()(
              options, _name('session.disable_quant_qdq'), _name('1')));
    }
    return options;
  }

  Pointer<Void> session(String path, {required int threads, bool unpacked = false}) {
    final options = _optionsFor(threads, unpacked);
    final Pointer<Void> at;
    if (Platform.isWindows) {
      final units = path.codeUnits;
      at = _take(units.length * 2 + 2);
      at.cast<Uint16>().asTypedList(units.length + 1)
        ..setAll(0, units)
        ..[units.length] = 0;
    } else {
      at = _text(utf8.encode(path)).cast();
    }
    try {
      final s = _made((out) => _at(7)
          .cast<NativeFunction<_Status Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>)>>()
          .asFunction<_Status Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>)>()(_env, at, options, out));
      _sessions.add(s);
      return s;
    } finally {
      _free(at);
    }
  }

  /// [work], and then all that was made in it let go of.
  T within<T>(T Function() work) {
    try {
      return work();
    } finally {
      _values.forEach(_dropValue);
      _values.clear();
      _held.forEach(_free);
      _held.clear();
    }
  }

  void release(List<Pointer<Void>> values) {
    for (final v in values) {
      if (_values.remove(v)) _dropValue(v);
    }
  }

  Pointer<Void> _value(Pointer<Void> data, int bytes, List<int> shape, int type) {
    final dims = _take(shape.length * 8).cast<Int64>();
    dims.asTypedList(shape.length).setAll(0, shape);
    try {
      final v = _made((out) => _tensor(_memory, data, bytes, dims, shape.length, type, out));
      _values.add(v);
      return v;
    } finally {
      _free(dims.cast());
    }
  }

  Pointer<Void> _hold(int bytes) {
    final p = _take(bytes);
    _held.add(p);
    return p;
  }

  Pointer<Void> floats(Float32List of, List<int> shape) {
    final p = _hold(of.length * 4);
    if (of.isNotEmpty) p.cast<Float>().asTypedList(of.length).setAll(0, of);
    return _value(p, of.length * 4, shape, 1);
  }

  Pointer<Void> ints(List<int> of, List<int> shape) {
    final p = _hold(of.length * 8);
    p.cast<Int64>().asTypedList(of.length).setAll(0, of);
    return _value(p, of.length * 8, shape, 7);
  }

  Pointer<Void> flag(bool of) {
    final p = _hold(1);
    p.cast<Uint8>().value = of ? 1 : 0;
    return _value(p, 1, const [1], 9);
  }

  /// [count] of [value]'s numbers from [from], where they are: only while it
  /// is held.
  Float32List view(Pointer<Void> value, int from, int count) =>
      (_made((out) => _data(value, out)).cast<Float>() + from).asTypedList(count);

  List<Pointer<Void>> run(Pointer<Void> session, Map<String, Pointer<Void>> give, List<String> ask) {
    final n = give.length, m = ask.length;
    final room = _take((2 * n + 2 * m) * 8).cast<Pointer<Void>>();
    try {
      var i = 0;
      for (final MapEntry(:key, :value) in give.entries) {
        room[i] = _name(key).cast();
        room[n + i] = value;
        i++;
      }
      for (var k = 0; k < m; k++) {
        room[2 * n + k] = _name(ask[k]).cast();
        room[2 * n + m + k] = nullptr;
      }
      final outs = room + (2 * n + m);
      final status = _run(session, nullptr, room.cast(), room + n, n, (room + 2 * n).cast(), m, outs);
      final made = [for (var k = 0; k < m; k++) if (outs[k] != nullptr) outs[k]];
      _values.addAll(made);
      _check(status);
      return made;
    } finally {
      _free(room.cast());
    }
  }

  void close() {
    _sessions.forEach(_release(95));
    _sessions.clear();
    _options.forEach(_release(100));
    _options.clear();
    _release(94)(_memory);
    _release(92)(_env);
    for (final p in _names.values) {
      _free(p.cast());
    }
    _names.clear();
  }
}
