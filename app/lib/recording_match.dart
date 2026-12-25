// An article's words laid over the recording its site made of it: where in
// the recording each sentence begins. The words are known, so the listener
// (speech_ear.dart) may mishear half of them; what it did make out is found
// in the text as one long string of letters is found in another, and each
// sentence then begins where the reader's pause before it ends.
//
// It is done a stretch at a time, beginning where the reader wants to
// listen, so that can start long before the whole has been heard.
//
// No Flutter here: it runs on an isolate of its own, and on a computer.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'speech_ear.dart';

const _plain = {
  'àáâãäåāăą': 'a', 'çćĉċč': 'c', 'ďđ': 'd', 'èéêëēĕėęě': 'e', 'ĝğġģ': 'g', 'ĥħ': 'h', 'ìíîïĩīĭįı': 'i', //
  'ĵ': 'j', 'ķ': 'k', 'ĺļľŀł': 'l', 'ñńņňŉ': 'n', 'òóôõöøōŏő': 'o', 'ŕŗř': 'r', 'śŝşšșſ': 's', 'ţťŧț': 't', //
  'ùúûüũūŭůűų': 'u', 'ŵ': 'w', 'ýÿŷ': 'y', 'źżž': 'z', 'ё': 'е', //
  // Greek by its sound: what is said alike is heard alike.
  'ά': 'α', 'έ': 'ε', 'ήηίιϊΐύυϋΰ': 'ι', 'όώω': 'ο', 'ς': 'σ',
};

final _plainOf = {
  for (final e in _plain.entries)
    for (final c in e.key.codeUnits) c: e.value.codeUnitAt(0),
};

final _pairs = RegExp('ου|ού|αι|αί|ει|εί|οι|οί|υι|υί');
final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// [text] as it sounds, near enough: its letters and figures alone, in lower
/// case, without accents.
String soundOf(String text) {
  final said = text.toLowerCase().replaceAllMapped(_pairs, (m) => switch (m[0]!) {
        'ου' || 'ού' => 'u',
        'αι' || 'αί' => 'ε',
        _ => 'ι',
      });
  final out = StringBuffer();
  for (var i = 0; i < said.length; i++) {
    final c = said.codeUnitAt(i);
    if (c < 0x80) {
      if ((c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39)) out.writeCharCode(c);
    } else if (_plainOf[c] case final plain?) {
      out.writeCharCode(plain);
    } else if (_letter.hasMatch(said[i])) {
      out.writeCharCode(c);
    }
  }
  return out.toString();
}

/// The recording is heard in turns of [earSeconds], one beginning this long
/// after another: the words at either edge are taken from the other turn.
const _step = 25;
const _edge = 2.5;

/// What has been heard of a recording [seconds] long.
class Heard {
  Heard(this.seconds)
      : turns = List.filled(math.max(1, ((seconds - 5) / _step).ceil()), false),
        _levels = Uint8List((seconds * 100).ceil() + 1);

  Heard._(this.seconds, this.turns, this._levels, this.words);

  /// The same, of a recording found to be [seconds] long: how long it is, is
  /// a near guess until all of it has come. The turn that was the last has
  /// its end elsewhere now, and is listened to again.
  Heard at(double seconds) {
    final now = Heard(seconds)..words = [for (final w in words) if (w.start < seconds) w];
    final kept = math.min(turns.length, now.turns.length);
    final moved = (seconds - this.seconds).abs() > .05;
    for (var t = 0; t < kept; t++) {
      now.turns[t] = turns[t] && !(moved && (t == turns.length - 1 || t == now.turns.length - 1));
    }
    now._levels.setRange(0, math.min(_levels.length, now._levels.length), _levels);
    return now;
  }

  final double seconds;

  /// Which of its turns have been listened to.
  final List<bool> turns;

  /// In the order they were said.
  List<HeardWord> words = [];

  /// How loud each hundredth of a second is, in decibels above -120.
  final Uint8List _levels;

  bool get all => !turns.contains(false);

  double get share => turns.where((t) => t).length / turns.length;

  /// The stretch whose words turn [t] gives.
  (double, double) _own(int t) =>
      (t == 0 ? 0 : t * _step + _edge, t == turns.length - 1 ? seconds : (t + 1) * _step + _edge);

  int _turnAt(double at) => ((at - _edge) / _step).floor().clamp(0, turns.length - 1);

  /// Whether all of [from]..[to] has been listened to.
  bool _knows(double from, double to) {
    for (var t = _turnAt(from); t <= _turnAt(math.max(from, to - .01)); t++) {
      if (!turns[t]) return false;
    }
    return true;
  }

  void _note(double from, Float32List pcm) {
    const by = earRate ~/ 100;
    final first = (from * 100).round();
    for (var f = 0; (f + 1) * by <= pcm.length && first + f < _levels.length; f++) {
      var sum = 0.0;
      for (var i = f * by; i < (f + 1) * by; i++) {
        sum += pcm[i] * pcm[i];
      }
      final db = 10 * math.log(sum / by + 1e-12) / math.ln10;
      _levels[first + f] = (db + 120).round().clamp(1, 255);
    }
  }

  void _take(double from, double to, Iterable<HeardWord> said) {
    words = [
      for (final w in words)
        if (w.start < from || w.start >= to) w,
      ...said,
    ]..sort((a, b) => a.start.compareTo(b.start));
  }

  /// How loud it is when someone speaks.
  int _speech = 0;
  var _speechOf = -1;

  int _spoken() {
    final known = turns.where((t) => t).length;
    if (known == _speechOf) return _speech;
    final count = List.filled(256, 0);
    for (final l in _levels) {
      count[l]++;
    }
    var left = (_levels.length - count[0]) ~/ 4;
    var level = 255;
    while (level > 0 && (left -= count[level]) > 0) {
      level--;
    }
    _speechOf = known;
    return _speech = level;
  }

  static const _quieter = 22;

  /// Whether someone may be speaking in [from]..[to].
  bool _loud(double from, double to) {
    final quiet = _spoken() - _quieter;
    final a = (from * 100).round().clamp(0, _levels.length), b = (to * 100).round().clamp(a, _levels.length);
    if (b - a < 10) return false;
    var n = 0;
    for (var i = a; i < b; i++) {
      if (_levels[i] > quiet) n++;
    }
    return n > (b - a) * .3;
  }

  /// The pauses of [from]..[to] of .15 s and more.
  List<(double, double)> _pauses(double from, double to) {
    final quiet = _spoken() - _quieter;
    final a = (from * 100).floor().clamp(0, _levels.length), b = (to * 100).ceil().clamp(a, _levels.length);
    bool still(int i) {
      var sum = 0, n = 0;
      for (var k = math.max(0, i - 2); k <= i + 2 && k < _levels.length; k++) {
        sum += _levels[k];
        n++;
      }
      return sum < quiet * n;
    }

    final out = <(double, double)>[];
    for (var i = a; i < b; i++) {
      if (!still(i)) continue;
      var j = i;
      while (j < _levels.length && still(j)) {
        j++;
      }
      if (j - i >= 15) out.add((i / 100, j / 100));
      i = j;
    }
    return out;
  }

  Map<String, Object?> toJson() => {
        'seconds': seconds,
        'turns': [for (final t in turns) t ? 1 : 0],
        'levels': base64Encode(_levels),
        'words': [
          for (final w in words) [w.text, (w.start * 100).round(), (w.end * 100).round()],
        ],
      };

  /// Null for what is not one, or is of a recording of quite another length
  /// than [seconds].
  static Heard? fromJson(Object? json, double seconds) {
    try {
      final m = json! as Map;
      final was = (m['seconds'] as num).toDouble();
      if ((was - seconds).abs() > math.max(5, seconds * .1)) return null;
      final heard = Heard(was);
      final turns = [for (final t in m['turns'] as List) t == 1];
      final levels = base64Decode(m['levels'] as String);
      if (turns.length != heard.turns.length || levels.length != heard._levels.length) return null;
      final read = Heard._(was, turns, levels, [
        for (final w in m['words'] as List)
          (text: (w as List)[0] as String, start: (w[1] as int) / 100, end: (w[2] as int) / 100),
      ]);
      return was == seconds ? read : read.at(seconds);
    } on Object {
      return null;
    }
  }
}

/// The sentences to be found in a recording, as they sound.
class SpokenText {
  SpokenText(this.sentences) : _said = [for (final s in sentences) soundOf(s)] {
    var at = 0;
    for (final s in _said) {
      _from.add(at);
      at += s.length;
    }
    _from.add(at);
    _all = _said.join();
  }

  final List<String> sentences;
  final List<String> _said;

  /// Each sentence's first letter in [_all], and the end of the last.
  final _from = <int>[];
  late final String _all;

  int get length => _said.length;

  /// How many letters there are before sentence [i].
  int _before(int i) => _from[i];

  int _letters(int i) => _said[i].length;

  /// Sentence -> its words: where each stands in it, and how many of its
  /// letters come before it.
  late final _words = [
    for (final s in sentences)
      () {
        final out = <({int start, int end, int before})>[];
        var before = 0;
        for (final m in RegExp(r'\S+').allMatches(s)) {
          final n = soundOf(m[0]!).length;
          if (n == 0) continue;
          out.add((start: m.start, end: m.end, before: before));
          before += n;
        }
        return out;
      }(),
  ];

  /// Stretches of [_all] of each length asked for that it has once: where.
  final _once = <int, Map<String, int>>{};

  Map<String, int> _marks(int k) => _once[k] ??= _single(_all, 0, _all.length, k);
}

Map<String, int> _single(String s, int from, int to, int k) {
  final out = <String, int>{};
  for (var i = from; i + k <= to; i++) {
    out.update(s.substring(i, i + k), (_) => -1, ifAbsent: () => i);
  }
  return out;
}

/// One sentence as it was found.
class _Found {
  _Found(this.share, this.time, this.first, this.last, this.missed);

  /// How much of it was made out.
  final double share;

  /// About when it begins; null when it was not found.
  final double? time;

  /// When the first and the last letter surely made out were said, and how
  /// many come before the first.
  final double? first;
  final double? last;
  final int missed;

  /// When it begins, once the pauses have been looked at.
  double start = 0;
}

/// Where in its recording each sentence is.
class Following {
  const Following._(this.stretches, this.known, this.words,
      {required this.follows, required this.found, required this.all});

  /// Nothing known yet of [length] sentences.
  Following.none(int length)
      : this._(List.filled(length, null), List.filled(length, false), const {}, follows: true, found: 0, all: false);

  /// Sentence -> its stretch in milliseconds, to where the next one begins:
  /// what the recording says beyond the text is heard with the sentence
  /// before it. Null when the recording does not say it, or it is not
  /// [known] yet.
  final List<({int from, int to})?> stretches;

  /// Sentence -> whether what [stretches] says of it is settled.
  final List<bool> known;

  /// Sentence -> its words as they are said, three numbers each: where it
  /// starts and ends in the sentence, and when, in milliseconds.
  final Map<int, Int32List> words;

  /// False when the recording says something else than the text: the
  /// sentences are then only spread over it.
  final bool follows;

  /// How much of the text was found in it, 0 to 1.
  final double found;

  /// Whether it was all listened to.
  final bool all;

  /// This, with nothing known but sentence [unit].
  Following _only(int unit) => Following._(
        [for (var i = 0; i < stretches.length; i++) i == unit ? stretches[i] : null],
        [for (var i = 0; i < known.length; i++) i == unit],
        {if (words[unit] case final said?) unit: said},
        follows: follows,
        found: found,
        all: false,
      );
}

/// The longest stretch played as one sentence.
const _longest = 120.0;

/// Lays a recording under a text, a turn of listening at a time.
class RecordingMatch {
  RecordingMatch({required this.text, required this.heard, required this.sound, required this.hear});

  final SpokenText text;
  final Heard heard;

  /// The recording from one second to another, at [earRate].
  final Future<Float32List> Function(double from, double to) sound;

  /// The words of such a stretch, timed from its start.
  final FutureOr<List<HeardWord>> Function(Float32List pcm) hear;

  /// The sentence the reader is at, or wants to be: what comes after it is
  /// listened to first.
  int wanted = 0;

  late Following following = _follow();

  List<_Found> _found = const [];

  /// How long after a sound begins the listener says it does, about.
  double _late = 0;

  /// The words of a sentence said from one time to another.
  Int32List? Function(int i, double from, double to)? _wordsAt;

  /// The sentences listened to again already.
  final _again = <int>{};

  /// Listened to this much with next to nothing of the text in it, it is
  /// another text's.
  static const _giveUpAfter = 6;
  static const _foundEnough = .3;

  bool _gaveUp = false;

  bool get done => _gaveUp || heard.all;

  /// The sentence told of before all was settled, and where it ends: being
  /// played by now, it keeps that end, and the next begins there.
  (int, int)? _promised;

  /// Listens to one more turn; false when there is none left. The sentence
  /// that is [wanted] is told of [early], once its place is known and before
  /// all that is unclear around it is listened to again: somebody waits for it.
  Future<bool> step({void Function(Following)? early}) async {
    if (done) return false;
    final turn = _next();
    final at = (turn * _step).toDouble();
    final (from, to) = heard._own(turn);
    final pcm = await sound(at, math.min(at + earSeconds, heard.seconds));
    heard._note(at, pcm);
    heard._take(from, to, _within(await hear(pcm), at, from, to));
    heard.turns[turn] = true;
    final unit = wanted;
    var waited = early != null && unit < text.length && !following.known[unit];
    void tell() {
      if (!waited) return;
      final now = following = _follow();
      final its = now.stretches[unit];
      if (!now.known[unit] || !now.follows || its == null) return;
      // Not with speech in it that nothing was made of yet.
      if (_gaps(its.from / 1000, its.to / 1000).isNotEmpty) return;
      waited = false;
      _promised = (unit, its.to);
      early!(now._only(unit));
    }

    tell();
    await _hearGaps(from, to, tell);
    following = _follow();
    if (await _hearAgain()) following = _follow();
    if (!heard.all && heard.turns.where((t) => t).length >= _giveUpAfter) {
      final letters = heard.words.fold<int>(0, (n, w) => n + w.text.length);
      if (following.found * text._all.length < letters * .1) {
        _gaveUp = true;
        following = _spread();
      }
    }
    return !done;
  }

  Iterable<HeardWord> _within(List<HeardWord> words, double at, double from, double to) => [
        for (final w in words)
          if (at + w.start >= from && at + w.start < to) (text: w.text, start: at + w.start, end: at + w.end),
      ];

  /// The turn to listen to next: the one where [wanted] should be, or the
  /// first not listened to after it.
  int _next() {
    final u = math.max(0, math.min(wanted, text.length - 1));
    final at = heard._turnAt(math.max(0.0, _about(u) - 3));
    if (following.known.isEmpty || following.known[u]) {
      final after = heard.turns.indexOf(false, at);
      return after < 0 ? heard.turns.indexOf(false) : after;
    }
    var best = -1;
    for (var t = 0; t < heard.turns.length; t++) {
      if (!heard.turns[t] && (best < 0 || (t - at).abs() < (best - at).abs())) best = t;
    }
    return best;
  }

  /// About when sentence [u] is said, going by those found around it.
  double _about(int u) {
    var a = u, b = u + 1;
    while (a >= 0 && (a >= _found.length || _found[a].time == null)) {
      a--;
    }
    while (b < _found.length && _found[b].time == null) {
      b++;
    }
    final (la, ta) = a < 0 ? (0, 0.0) : (text._before(a), _found[a].start);
    final (lb, tb) = b >= _found.length ? (text._all.length, heard.seconds) : (text._before(b), _found[b].start);
    return lb <= la ? ta : ta + (tb - ta) * (text._before(u) - la) / (lb - la);
  }

  /// Where there is speech in [from]..[to] and no words, it is listened to
  /// again from elsewhere: the listener gives up at times, or goes round in
  /// circles. [heardMore] is called after each time.
  Future<void> _hearGaps(double from, double to, void Function() heardMore) async {
    for (var turn = 0; turn < 4; turn++) {
      final gaps = _gaps(from, to);
      if (gaps.isEmpty) return;
      for (final (a, b) in gaps) {
        final at = math.max(0.0, a - .3 - turn * 1.1);
        final said = _within(await _listen(at, b + 1.5), at, a - .1, b);
        if (said.isEmpty) continue;
        heard._take(a - .05, b - .05, said);
        heardMore();
      }
    }
  }

  /// Where there is speech in [from]..[to] and no words.
  List<(double, double)> _gaps(double from, double to) {
    final gaps = <(double, double)>[];
    var last = from;
    for (final w in heard.words) {
      if (w.start < from || w.start >= to) continue;
      if (w.start - last > 2.5) gaps.add((last, w.start));
      // A word drawn out over seconds stands for some not heard.
      last = math.max(last, math.min(w.end, w.start + 1.5));
    }
    if (to - last > 2.5) gaps.add((last, to));
    return gaps..removeWhere((g) => !heard._loud(g.$1, g.$2));
  }

  Future<List<HeardWord>> _listen(double from, double to) async =>
      hear(await sound(from, math.min(math.min(to, from + earSeconds), heard.seconds)));

  /// Where the text and what was heard do not agree, it is listened to
  /// again, and the hearing most like the text is taken. Whether any was.
  Future<bool> _hearAgain() async {
    var better = false;
    final f = _found;
    for (var i = 0; i < f.length; i++) {
      if (f[i].share >= .5) continue;
      var j = i;
      while (j + 1 < f.length && f[j + 1].share < .5) {
        j++;
      }
      final first = i;
      i = j;
      if (_again.contains(first)) continue;
      final before = first == 0 ? null : f[first - 1];
      final after = j + 1 == f.length ? null : f[j + 1];
      final from = before?.last ?? 0.0;
      final to = after?.time ?? heard.seconds;
      if (!heard._knows(from, to)) continue;
      _again.add(first);
      final want = text._all.substring(text._from[first], text._from[j + 1]);
      // Nothing to listen to there, or far too little for it: not read out.
      if (want.length < 4 || to - from < want.length * .025 || !heard._loud(from, to)) continue;
      double like(Iterable<HeardWord> words) {
        final said = soundOf(words.map((w) => w.text).join(' '));
        final m = Int32List(want.length)..fillRange(0, want.length, -1);
        _align(want, 0, want.length, said, 0, said.length, m);
        return 2 * m.where((x) => x >= 0).length / (want.length + said.length);
      }

      final had = [for (final w in heard.words) if (w.start >= from - .05 && w.start < to - .05) w];
      var most = like(had);
      Iterable<HeardWord>? best;
      for (final back in const [.2, 1.0, 2.5, 5.0]) {
        final at = math.max(0.0, from - back);
        final said = _within(await _listen(at, to + 2), at, from - .05, to - .05);
        final v = like(said);
        if (v > most + .05) (most, best) = (v, said);
        if (most > .9) break;
      }
      if (best != null) {
        heard._take(from - .05, to - .05, best);
        better = true;
      }
    }
    return better;
  }

  Following _follow() {
    final n = text.length;
    if (n == 0 || text._all.isEmpty || heard.words.isEmpty) return heard.all ? _spread() : Following.none(n);
    final letters = StringBuffer();
    final times = <double>[];
    // Where in the letters heard something not listened to lies between.
    final holes = <int>{};
    var last = 0.0;
    for (var i = 0; i < heard.words.length; i++) {
      final w = heard.words[i];
      if (!heard._knows(last, w.start)) holes.add(times.length);
      final said = soundOf(w.text);
      // No longer than a word is, nor into the next: one drawn out over what
      // was not heard at first still ends where it did then.
      var end = math.min(w.end, w.start + 1.5);
      if (i + 1 < heard.words.length) end = math.max(w.start, math.min(end, heard.words[i + 1].start));
      for (var k = 0; k < said.length; k++) {
        final at = w.start + (end - w.start) * k / said.length;
        times.add(times.isEmpty ? at : math.max(times.last, at));
      }
      letters.write(said);
      last = math.max(last, w.start);
    }
    if (!heard._knows(last, heard.seconds)) holes.add(times.length);
    final m = Int32List(text._all.length)..fillRange(0, text._all.length, -1);
    _lay(text, letters.toString(), holes, m);
    _found = [for (var i = 0; i < n; i++) _sentence(text._from[i], text._from[i + 1], m, times)];
    _begin();
    _wordsAt = (int i, double from, double to) => _marks(i, from, to, m, times);
    final found = [for (var i = 0; i < n; i++) if (_found[i].time != null) i];
    final share = found.fold<int>(0, (s, i) => s + text._letters(i)) / text._all.length;
    if (heard.all && share < _foundEnough) return _spread(share);
    return _stretch(found, share);
  }

  static _Found _sentence(int from, int to, Int32List m, List<double> times) {
    final hit = [for (var p = from; p < to; p++) if (m[p] >= 0) p];
    final share = hit.length / math.max(1, to - from);
    if (hit.isEmpty || share < .35) return _Found(share, null, null, null, 0);
    bool together(int p, int by) => p + by >= 0 && p + by < m.length && m[p + by] >= 0 && m[p + by] == m[p] + by;
    // From the first of it that was surely heard, less what comes before
    // that, at the pace it goes there.
    var run = [for (final p in hit) if (together(p, 3)) p];
    if (run.isEmpty) run = hit;
    final f = run.first;
    final at = times[m[f]];
    final on = run.last - f >= 8 ? run.last : null;
    final pace = on == null ? .065 : ((times[m[on]] - at) / (on - f)).clamp(.03, .12);
    final sure = [for (final p in hit) if (together(p, 2) || together(p, -2)) p];
    return _Found(
      share,
      math.max(0, at - math.min(f - from, 60) * pace),
      sure.isEmpty ? null : times[m[sure.first]],
      sure.isEmpty ? null : times[m[sure.last]],
      sure.isEmpty ? 0 : sure.first - from,
    );
  }

  /// When each sentence found begins: where a pause ends, between the last
  /// sure letter of the one before and the first of its own.
  void _begin() {
    var last = 0.0;
    for (var i = 0; i < _found.length; i++) {
      final f = _found[i];
      final time = f.time;
      if (time == null) continue;
      final first = f.first;
      final hi = first == null ? time + .3 : first + .12;
      final before = i == 0 ? null : _found[i - 1].last;
      final lo = first == null ? time - .7 : math.max(hi - 1.6 - f.missed * .09, before == null ? -1.0 : before - .8);
      double? best;
      var most = double.negativeInfinity;
      for (final (a, b) in heard._pauses(math.max(0, lo - .7), hi + .2)) {
        if (b > hi + .1 || b < lo || a < lo - .6) continue;
        // As many letters were not made out before it as fit in between.
        final v = math.min(b - a, .7) - (((first ?? time) - .2 - b) - f.missed * .065).abs();
        if (v > most) (most, best) = (v, b);
      }
      last = f.start = math.max(best == null ? time - .2 : best - .05, i == 0 ? 0 : last);
    }
    final late = [
      for (final f in _found)
        if (f.missed == 0 && f.first != null) f.first! - f.start,
    ]..sort();
    _late = late.isEmpty ? 0 : late[late.length ~/ 2].clamp(0.0, .4);
  }

  /// When each word of sentence [i] is said, those not made out set between
  /// their neighbours; null for one word, or none made out.
  Int32List? _marks(int i, double from, double to, Int32List m, List<double> times) {
    final words = text._words[i];
    if (words.length < 2) return null;
    final first = text._before(i), length = text._letters(i);
    final at = List<double?>.filled(words.length + 1, null);
    at.first = from;
    for (var w = 1; w < words.length; w++) {
      final begins = first + words[w].before;
      final ends = first + (w + 1 < words.length ? words[w + 1].before : length);
      for (var p = begins; p < ends; p++) {
        if (m[p] < 0) continue;
        at[w] = (times[m[p]] - (p - begins) * .065 - _late).clamp(from, to);
        break;
      }
    }
    if (!at.skip(1).any((t) => t != null)) return null;
    // About where its last letter is, not where the pause after it ends.
    final last = _found[i].last;
    at.last = last == null ? to : (last - _late + .1).clamp(from, to);
    final out = Int32List(words.length * 3);
    var before = from;
    for (var w = 0; w < words.length; w++) {
      var t = at[w];
      if (t == null) {
        var next = w + 1;
        while (at[next] == null) {
          next++;
        }
        t = before + math.max(0, at[next]! - before) / (next - w + 1);
      }
      before = math.max(before, t);
      out.setRange(w * 3, w * 3 + 3, [words[w].start, words[w].end, (before * 1000).round()]);
    }
    return out;
  }

  Following _stretch(List<int> found, double share) {
    final n = text.length;
    final at = List<double?>.filled(n, null);
    final known = List.filled(n, false);
    for (final i in found) {
      at[i] = _found[i].start;
    }
    // How long a letter takes, as most sentences go.
    final paces = [
      for (final i in found)
        if (i + 1 < n && at[i + 1] != null && text._letters(i) >= 20) (at[i + 1]! - at[i]!) / text._letters(i),
    ]..sort();
    final pace = paces.isEmpty ? .065 : paces[paces.length ~/ 2];

    // Those not found, between one that was and the next: read out all the
    // same when there is time for them.
    void between(int a, int b) {
      final from = a < 0 ? 0.0 : at[a]!, to = b >= n ? heard.seconds : at[b]!;
      if (!heard._knows(from, to)) return;
      known.fillRange(a + 1, b, true);
      if (a >= 0) known[a] = heard._knows(math.max(0, _found[a].time! - 1), from);
      final own = a < 0 ? 0 : text._letters(a);
      final missing = text._before(b) - text._before(a + 1);
      final spare = to - from - own * pace;
      if (missing > 0 && spare >= missing * pace / 2) {
        for (var i = a + 1; i < b; i++) {
          if (text._letters(i) == 0) continue;
          final share = (text._before(i) - text._before(math.max(a, 0))) / (own + missing);
          final guess = from + (to - from) * share;
          at[i] = i == 0 && a < 0 ? 0 : _pauseNear(guess, from, to);
        }
      } else if (a < 0 && b > 0 && to > .3) {
        // What it says before the text begins, with the title.
        at[0] = 0;
      }
    }

    var a = -1;
    for (final b in found.followedBy([n])) {
      if (a >= 0 || b < n) between(a, b);
      a = b;
    }
    return _close(at, known, follows: true, found: share);
  }

  double _pauseNear(double at, double from, double to) {
    double? best;
    for (final (_, end) in heard._pauses(math.max(from, at - 1.5), math.min(to, at + 1.5))) {
      if (end < to && (best == null || (end - at).abs() < (best - at).abs())) best = end;
    }
    return best == null ? at : math.max(from, best - .05);
  }

  Following _close(List<double?> at, List<bool> known, {required bool follows, required double found}) {
    final out = List<({int from, int to})?>.filled(at.length, null);
    final words = <int, Int32List>{};
    var next = heard.seconds;
    for (var i = at.length - 1; i >= 0; i--) {
      final from = at[i];
      if (from == null || !known[i]) {
        if (from != null) next = from;
        continue;
      }
      var begin = math.min(from, next), end = next;
      if (end - begin > _longest) {
        // More than belongs to one sentence: before the text, the last of it.
        if (i == 0 && _found.isNotEmpty && _found[0].time == null) {
          begin = end - _longest;
        } else {
          end = begin + _longest;
        }
      }
      out[i] = (from: (begin * 1000).round(), to: (end * 1000).round());
      if (follows && _found[i].time != null) {
        if (_wordsAt?.call(i, begin, end) case final said?) words[i] = said;
      }
      next = from;
    }
    if (_promised case (final unit, final to) when known[unit]) {
      final its = out[unit];
      if (its != null && its.from < to) out[unit] = (from: its.from, to: to);
      for (var i = unit + 1; i < out.length && known[i]; i++) {
        final after = out[i];
        if (after == null) continue;
        // One that was over by then has been heard with it.
        out[i] = after.to > to ? (from: to, to: after.to) : null;
        if (out[i] != null) break;
        words.remove(i);
      }
    }
    return Following._(out, known, words, follows: follows, found: found, all: heard.all);
  }

  /// The sentences spread over the recording by their length.
  Following _spread([double found = 0]) {
    final n = text.length, letters = text._all.length;
    return _close(
      [for (var i = 0; i < n; i++) text._letters(i) == 0 ? null : heard.seconds * text._before(i) / letters],
      List.filled(n, true),
      follows: false,
      found: found,
    );
  }
}

/// Finds [said] in [text]: which letter of it each one of the text is, in
/// [m], -1 for one it has not. [holes]: before which letters of [said]
/// something was not listened to.
void _lay(SpokenText text, String said, Set<int> holes, Int32List m) {
  final gaps = holes.toList()..sort();
  final whole = text._all;

  void lay(int a0, int a1, int b0, int b1, int k) {
    final n = a1 - a0, l = b1 - b0;
    if (n <= 0 || l <= 0) return;
    final open = [for (final h in gaps) if (h >= b0 && h <= b1) h];
    if ((n * l <= 300000 && open.isEmpty) || k < 6) {
      if (open.isNotEmpty) {
        // Part of the text was not listened to: only the ends of what was
        // are beside the text's.
        final head = open.first - b0, tail = b1 - open.last;
        if (head > 0) {
          _align(whole, a0, math.min(a1, a0 + head * 3 ~/ 2 + 80), said, b0, open.first, m, freeEnd: true);
        }
        if (tail > 0) {
          _align(whole, math.max(a0, a1 - tail * 3 ~/ 2 - 80), a1, said, open.last, b1, m, freeStart: true);
        }
        return;
      }
      _align(whole, a0, a1, said, b0, b1, m);
      return;
    }
    final here = n == whole.length ? text._marks(k) : _single(whole, a0, a1, k);
    final there = _single(said, b0, b1, k);
    final both = [
      for (final e in there.entries)
        if (e.value >= 0)
          if (here[e.key] case final i? when i >= 0) (i, e.value),
    ]..sort((x, y) => x.$1.compareTo(y.$1));
    final chain = _longestChain(both);
    if (chain.isEmpty) return lay(a0, a1, b0, b1, k - 2);
    var a = a0, b = b0;
    for (final (i, j) in chain) {
      // One that overlaps the last but does not go on from it.
      if (i > a && j <= b || j > b && i <= a) continue;
      if (i > a) lay(a, i, b, j, k - 2);
      for (var q = 0; q < k; q++) {
        if (i + q >= a && j + q >= b) m[i + q] = j + q;
      }
      a = math.max(a, i + k);
      b = math.max(b, j + k);
    }
    lay(a, a1, b, b1, k - 2);
  }

  lay(0, whole.length, 0, said.length, 10);
}

/// The most of [pairs], in order of their first, whose seconds rise too.
List<(int, int)> _longestChain(List<(int, int)> pairs) {
  final ends = <int>[];
  final before = Int32List(pairs.length);
  for (var n = 0; n < pairs.length; n++) {
    var lo = 0, hi = ends.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (pairs[ends[mid]].$2 < pairs[n].$2) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    before[n] = lo == 0 ? -1 : ends[lo - 1];
    if (lo == ends.length) {
      ends.add(n);
    } else {
      ends[lo] = n;
    }
  }
  final out = <(int, int)>[];
  for (var n = ends.isEmpty ? -1 : ends.last; n >= 0; n = before[n]) {
    out.add(pairs[n]);
  }
  return out.reversed.toList();
}

/// The best way to lay [y]'s letters [b0]..[b1] over [x]'s [a0]..[a1], into
/// [m]: two for a letter that is the same, less one for one that is not or
/// is missing. With [freeStart] or [freeEnd], [x] may begin before it or go
/// on after it.
void _align(String x, int a0, int a1, String y, int b0, int b1, Int32List m, {bool freeStart = false, bool freeEnd = false}) {
  final n = a1 - a0, l = b1 - b0;
  if (n <= 0 || l <= 0 || n * l > 6000000) return;
  final way = Uint8List((n + 1) * (l + 1));
  var above = Int32List(l + 1), here = Int32List(l + 1);
  for (var j = 0; j <= l; j++) {
    above[j] = -j;
  }
  var end = n;
  var most = -(1 << 30);
  for (var i = 1; i <= n; i++) {
    here[0] = freeStart ? 0 : -i;
    final c = x.codeUnitAt(a0 + i - 1);
    for (var j = 1; j <= l; j++) {
      final both = above[j - 1] + (c == y.codeUnitAt(b0 + j - 1) ? 2 : -1);
      final up = above[j] - 1, left = here[j - 1] - 1;
      if (both >= up && both >= left) {
        here[j] = both;
      } else if (up >= left) {
        here[j] = up;
        way[i * (l + 1) + j] = 1;
      } else {
        here[j] = left;
        way[i * (l + 1) + j] = 2;
      }
    }
    if (freeEnd && here[l] > most) (most, end) = (here[l], i);
    (above, here) = (here, above);
  }
  var i = end, j = l;
  while (i > 0 && j > 0) {
    switch (way[i * (l + 1) + j]) {
      case 0:
        if (x.codeUnitAt(a0 + i - 1) == y.codeUnitAt(b0 + j - 1)) m[a0 + i - 1] = b0 + j - 1;
        i--;
        j--;
      case 1:
        i--;
      default:
        j--;
    }
  }
}
