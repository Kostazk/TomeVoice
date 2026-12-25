import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'video.dart';

// The captions a machine writes have no full stops: a voice reads them in one
// breath, and nothing says where a sentence is. A small model, part of the
// app, says where they go and which words begin with a capital, for English.
// The words are never its own: only its marks and capitals are taken.

/// [said] with full stops, commas and capitals, when it is English without
/// them; else, or when the model cannot be used, as it is.
Future<List<VideoLine>> punctuated(List<VideoLine> said) async {
  if (!wantsPunctuation(said)) return said;
  Directory? dir;
  try {
    final to = dir = await Directory.systemTemp.createTemp('punctuation');
    for (final file in const ['en.onnx', 'en.vocab']) {
      final data = await rootBundle.load('assets/punctuation/$file');
      await File('${to.path}/$file').writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    }
    return await _inIsolate(said, to.path);
  } on Object {
    return said;
  } finally {
    try {
      await dir?.delete(recursive: true);
    } on Object {
      // The phone clears that folder itself.
    }
  }
}

// Top-level, so what is sent to the isolate is the words alone.
Future<List<VideoLine>> _inIsolate(List<VideoLine> said, String dir) => Isolate.run(() {
      sherpa.initBindings();
      final model = sherpa.OnlinePunctuation(
        config: sherpa.OnlinePunctuationConfig(
          model: sherpa.OnlinePunctuationModelConfig(
            cnnBiLstm: '$dir/en.onnx',
            bpeVocab: '$dir/en.vocab',
            numThreads: 2,
            debug: false,
          ),
        ),
      );
      try {
        return withPunctuation(said, model.addPunct);
      } finally {
        model.free();
      }
    });

final _spaces = RegExp(r'\s+');
final _ended = RegExp(r'[.?!…]["”’)\]]*$');
final _marked = RegExp(r'[.,?!…:;]["”’)\]]*$');
final _notItsWords = RegExp(r"[^\p{L}\p{N}']", unicode: true);

/// Not what is not said, in captions: "[Music]", ">>", "♪"; nor an address,
/// whose one word may be more than the model takes in at once.
bool _isSpoken(String word) =>
    !RegExp(r'^[\[(]|[\])]$').hasMatch(word) && _plain(word).isNotEmpty && _plain(word).length <= 40;

String _plain(String word) => word.replaceAll('’', "'").replaceAll(_notItsWords, '').toLowerCase();

/// Whether [said] is English with next to no full stops in it.
bool wantsPunctuation(List<VideoLine> said) {
  const common = {'the', 'and', 'of', 'to', 'that', 'is', 'you', 'it', 'was', 'for', 'with', 'this'};
  var words = 0;
  var ends = 0;
  var english = 0;
  for (final l in said) {
    if (l.heading) continue;
    for (final word in l.text.split(_spaces)) {
      if (!_isSpoken(word)) continue;
      words++;
      if (_ended.hasMatch(word)) ends++;
      if (common.contains(_plain(word))) english++;
    }
  }
  return words >= 40 && words > ends * 60 && english > words * 0.1;
}

/// [said] with the marks and capitals that [add] gives its words. That takes
/// words with spaces between them, and gives the same words back.
List<VideoLine> withPunctuation(List<VideoLine> said, String Function(String words) add) {
  final out = <VideoLine>[];
  final part = <VideoLine>[];
  void end() {
    out.addAll(_part(part, add));
    part.clear();
  }

  for (final l in said) {
    if (l.heading) {
      end();
      out.add(l);
    } else {
      part.add(l);
    }
  }
  end();
  return out;
}

/// The words asked for at a time, and letters: more than the model takes in
/// at once is mixed up by it.
const _most = 80;
const _mostLetters = 420;

/// How many of them are asked for again with those after: a word is judged
/// best with others on either side.
const _again = 24;

List<VideoLine> _part(List<VideoLine> part, String Function(String words) add) {
  final lines = [for (final l in part) l.text.split(_spaces)];
  // Which of the lines, and which word of that, each word spoken is.
  final at = <(int, int)>[
    for (final (i, words) in lines.indexed)
      for (final (k, word) in words.indexed)
        if (_isSpoken(word)) (i, k),
  ];
  final plain = [for (final (i, k) in at) _plain(lines[i][k])];
  final given = List<String?>.filled(plain.length, null);
  final inside = List<int>.filled(plain.length, -1);
  for (var from = 0; from < plain.length;) {
    var to = from + 1;
    var letters = plain[from].length;
    while (to < plain.length && to - from < _most && letters + plain[to].length < _mostLetters) {
      letters += plain[to++].length + 1;
    }
    final got = add(plain.sublist(from, to).join(' ')).trim().split(_spaces);
    if (got.length == to - from) {
      for (var i = from; i < to; i++) {
        final deep = math.min(from == 0 ? _most : i - from, to == plain.length ? _most : to - 1 - i);
        if (deep > inside[i] && _plain(got[i - from]) == plain[i]) {
          inside[i] = deep;
          given[i] = got[i - from];
        }
      }
    }
    if (to == plain.length) break;
    from = math.max(from + 1, to - _again);
  }
  var begins = true;
  for (final (n, (i, k)) in at.indexed) {
    lines[i][k] = _written(lines[i][k], plain[n], given[n], begins: begins);
    begins = _ended.hasMatch(lines[i][k]);
  }
  return [
    for (final (i, l) in part.indexed) (at: l.at, text: lines[i].join(' '), heading: false),
  ];
}

/// [word] as the model has it in [given], [begins] a sentence or not: a mark
/// after it, unless it had one, and a capital.
String _written(String word, String plain, String? given, {required bool begins}) {
  final mark = given == null || _marked.hasMatch(word) ? '' : RegExp(r'[.,?]$').firstMatch(given)?[0] ?? '';
  final letters = given == null ? '' : given.replaceAll(RegExp(r"[^\p{L}]", unicode: true), '');
  final first = word.indexOf(RegExp(r'\p{L}', unicode: true));
  final capital = begins ||
      RegExp(r"^i('(m|d|ll|ve))?$").hasMatch(plain) ||
      (letters.isNotEmpty && letters[0] != letters[0].toLowerCase());
  // "BBC", "TS": more than three are most often a slip, and "UM" always.
  final all = letters.length > 1 &&
      letters.length <= 3 &&
      letters == letters.toUpperCase() &&
      letters.length == plain.length &&
      !const {'um', 'uh', 'er', 'ah', 'oh', 'hm', 'mr', 'mrs', 'ms', 'dr', 'st', 'us'}.contains(plain);
  var written = word;
  if (all) {
    written = word.toUpperCase();
  } else if (capital && first == word.indexOf(RegExp(r'[\p{L}\p{N}]', unicode: true)) && first >= 0) {
    written = word.replaceRange(first, first + 1, word[first].toUpperCase());
  }
  return '$written$mark';
}
