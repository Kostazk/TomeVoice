import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show countWords;

import 'article.dart';
import 'video.dart';

// A transcript copied from anywhere: YouTube's own list of it, another app, a
// file of subtitles. Each writes it in its own way, so it is known by its
// shape: lines that begin with a time, the times going up from the start, at
// the pace of somebody speaking. And when each word of an article made of one
// was said, so its video can be watched from there.

/// A transcript among copied words: its [title], when one stands over it, its
/// lines, and how many words round it were [left] out.
typedef CopiedTranscript = ({String? title, List<VideoLine> lines, int left});

/// Fewer lines with a time than this are no transcript.
const _leastLines = 5;

const _clock = r'(?:\d{1,2}:)?\d{1,3}:[0-5]\d(?:[.,]\d{1,3})?';

/// A time that begins a line, as they are written: "0:08", "[00:08]",
/// "(1:02:03)", "00:00:08,120 --> 00:00:12,000", "[(00:08)](https://…)".
final _timed = RegExp('^[-•*\\s]*[\\[(]{0,2}(?:(\\d{1,2}):)?(\\d{1,3}):([0-5]\\d)(?:[.,]\\d{1,3})?[\\])]{0,2}'
    '(?:\\(https?://[^\\s)]*\\)\\]?)?'
    '(?:\\s*(?:-->|[-–—])\\s*[\\[(]?$_clock[\\])]?(?:\\s+(?:align|position|line|size):\\S+)*)?'
    '(?!\\s*(?:[ap]\\.?\\s?m\\b|[πμ]\\.?\\s?μ))[\\s:|–—-]*', caseSensitive: false);

/// A time in the copy, and what is under it until the next.
class _Row {
  _Row(this.at, this.first, String beside) {
    if (beside.isNotEmpty) add(beside, first);
  }

  final int at;

  /// The line of the copy it begins on.
  final int first;
  final said = <String>[];

  /// The line each of those is.
  final _on = <int>[];
  int get last => _on.lastOrNull ?? first;

  void add(String words, int line) {
    said.add(words.replaceAll(RegExp(r'<[^>]{1,40}>'), '').trim());
    _on.add(line);
  }

  /// Leaves [most] of its lines, and none after a gap: what follows the last
  /// time of all is that one's, and then the page's.
  void end(int most) {
    var n = math.min(said.length, 1);
    while (n < said.length && n < most && _on[n] == _on[n - 1] + 1) {
      n++;
    }
    said.length = n;
    _on.length = n;
  }

  String get text => said.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// What is said in a video, on the page the app's browser made of what its
/// own page shows: the rows of its transcript, or the file of its captions
/// (see ArticleBrowserActivity). Empty for any other page.
List<VideoLine> wordsOnPage(String html) {
  final file = RegExp(r'<pre data-tv-captions[^>]*>(.*?)</pre>', dotAll: true).firstMatch(html);
  return file == null ? transcriptIn(html) : transcriptInWords(plainOfHtml(file[1]!))?.lines ?? const [];
}

/// The transcript in [copied]; null when there is none: an article, a list
/// with times in it, the hours of a day.
CopiedTranscript? transcriptInWords(String copied) {
  final subtitles = RegExp(r'\d\s*-->\s*\d').hasMatch(copied);
  final lines = [for (final l in copied.replaceAll('\r', '').split('\n')) l.trim()];
  if (subtitles) _dropNotes(lines);
  int words(List<_Row> rows) => rows.fold(0, (n, r) => n + countWords(r.text));
  var run = <_Row>[];
  var best = <_Row>[];
  void end() {
    run = _withoutStrays(run);
    if (run.length > 1) {
      final most = [for (final r in run.take(run.length - 1)) r.said.length]..sort();
      run.last.end(most[most.length ~/ 2]);
    }
    if (_spoken(run, words(run), subtitles: subtitles) && words(run) > words(best)) best = run;
    run = [];
  }

  for (final (i, line) in lines.indexed) {
    if (line.isEmpty) continue;
    final m = _timed.firstMatch(line);
    if (m == null) {
      if (run.isNotEmpty) run.last.add(line, i);
      continue;
    }
    final at = int.parse(m[1] ?? '0') * 3600 + int.parse(m[2]!) * 60 + int.parse(m[3]!);
    if (run.isNotEmpty && at < run.last.at) end();
    run.add(_Row(at, i, line.substring(m.end).trim()));
  }
  end();
  if (best.isEmpty) return null;

  final out = <VideoLine>[];
  final over = [
    for (final l in lines.take(best.first.first))
      if (l.isNotEmpty && !RegExp(r'^(\d+|WEBVTT.*)$').hasMatch(l)) l,
  ];
  if (over.isNotEmpty && isChapterLine(over.last)) {
    out.add((at: best.first.at, text: over.removeLast(), heading: true));
  }
  if (subtitles) _plainRows(best);
  final label = _Label.of(best);
  for (final (i, r) in best.indexed) {
    final chapter = r.said.length > 1 && isChapterLine(r.said.last) ? r.said.removeLast() : null;
    final text = label == null ? r.text : label.off(r.text, r.at);
    if (text.isNotEmpty) out.add((at: r.at, text: text, heading: false));
    if (chapter != null) out.add((at: i + 1 < best.length ? best[i + 1].at : r.at, text: chapter, heading: true));
  }
  // Over the transcript alone, its first line is what it is called. Over a
  // whole page of other things, nothing says which line is.
  final title = over.length > 4
      ? null
      : over.where((l) => countWords(l) >= 2 && l.length <= 140 && !l.contains('://')).firstOrNull;
  int count(Iterable<String> of) => of.fold(0, (n, l) => n + countWords(l));
  final kept = count(lines.getRange(best.first.first, best.last.last + 1)) + countWords(title ?? '');
  final left = count(lines) - kept - (out.first.heading ? countWords(out.first.text) : 0);
  return (title: title, lines: out, left: math.max(0, left));
}

/// Empties what a file of subtitles says of itself, among its [lines]: a
/// block that begins with NOTE, STYLE or REGION, to the next empty line.
void _dropNotes(List<String> lines) {
  var note = false;
  for (final (i, l) in lines.indexed) {
    if (l.isEmpty) note = false;
    if (RegExp(r'^(NOTE|STYLE|REGION)\b').hasMatch(l) && (i == 0 || lines[i - 1].isEmpty)) note = true;
    if (note) lines[i] = '';
  }
}

/// The [rows] of a file of subtitles without the number of the next one. And
/// each line once: a machine's captions come in under the last line and move
/// up, and are kept so, every line twice. A person's that say a thing twice
/// mean it.
void _plainRows(List<_Row> rows) {
  final again = <_Row>[];
  String? before;
  for (final r in rows) {
    if (r.said.isNotEmpty && RegExp(r'^\d+$').hasMatch(r.said.last)) r.said.removeLast();
    if (r.said.isEmpty) continue;
    if (r.said.first == before) again.add(r);
    before = r.said.last;
  }
  if (again.length * 2 <= rows.length) return;
  for (final r in again) {
    r.said.removeAt(0);
  }
}

/// [rows] without the few at either end that are far from the others: how long
/// other videos are, on the same page.
List<_Row> _withoutStrays(List<_Row> rows) {
  var from = 0;
  var to = rows.length;
  for (var i = 1; i < rows.length; i++) {
    if (rows[i].at - rows[i - 1].at <= 180) continue;
    if (i < _leastLines) from = i;
    if (rows.length - i < _leastLines) to = math.min(to, i);
  }
  return from < to ? rows.sublist(from, to) : const [];
}

/// Whether [rows], with so many [words], go as speech does: from the start,
/// and with enough said in each minute. The hours of a day begin later, and
/// the parts of a video have few words to them.
bool _spoken(List<_Row> rows, int words, {required bool subtitles}) {
  if (rows.length < _leastLines) return false;
  // Nothing else is written so, however little is said.
  if (subtitles) return true;
  if (rows.first.at > 120) return false;
  final steps = [for (var i = 1; i < rows.length; i++) rows[i].at - rows[i - 1].at]..sort();
  final minutes = math.max(1, (rows.last.at - rows.first.at) / 60);
  // Nobody says four hundred words in one: those are the verses of a book.
  final seconds = math.max(1, rows.last.at - rows.first.at);
  return steps[steps.length ~/ 2] <= 120 && words / minutes >= 40 && (seconds < 20 || words / seconds * 60 <= 400);
}

/// The words of [html], as transcriptHtml makes it, a paragraph to a line.
String wordsOfTranscript(String html) => [
      for (final m in RegExp(r'<(p|h2) [^>]*>(.*?)</\1>', dotAll: true).allMatches(html)) plainOfHtml(m[2]!).trim(),
    ].join('\n\n');

/// A time, and which of its parts is said last when it is said in words: 0
/// its hours, 1 its minutes, 2 its seconds; and whether that is one.
typedef _LastPart = (int part, bool one);

/// The time in words beside each, for those who cannot see it. It is copied
/// too, run together with what is said: "0:088 secondsmen leaning together".
class _Label {
  const _Label._(this._units);

  /// What stands between its last number and what is said.
  final Map<_LastPart, String> _units;

  static const _known = {
    'second': 'seconds', 'minute': 'minutes', 'hour': 'hours', //
    'δευτερόλεπτο': 'δευτερόλεπτα', 'λεπτό': 'λεπτά', 'ώρα': 'ώρες',
    'seconde': 'secondes', 'heure': 'heures',
    'Sekunde': 'Sekunden', 'Minute': 'Minuten', 'Stunde': 'Stunden',
    'segundo': 'segundos', 'minuto': 'minutos', 'hora': 'horas',
    'secondo': 'secondi', 'ora': 'ore',
  };

  /// Null when [rows] have none.
  static _Label? of(List<_Row> rows) {
    final tails = <_LastPart, List<String>>{};
    var labelled = 0;
    for (final r in rows) {
      final found = _numbered(r.text, r.at);
      if (found == null) continue;
      labelled++;
      (tails[found.$1] ??= []).add(found.$2);
    }
    if (labelled < rows.length * 0.8) return null;
    return _Label._({
      for (final MapEntry(:key, :value) in tails.entries) key: _unit(value, one: key.$2),
    });
  }

  /// The word for that part, which all of [tails] begin with; empty when it
  /// cannot be told.
  static String _unit(List<String> tails, {required bool one}) {
    final gap = tails.first.substring(0, tails.first.length - tails.first.trimLeft().length);
    for (final MapEntry(key: single, value: many) in _known.entries) {
      for (final unit in one ? [single] : [many, single]) {
        if (tails.every((t) => t.startsWith('$gap$unit'))) return '$gap$unit';
      }
    }
    // Another language: what they all share, when there are enough to tell.
    if (tails.length < 5) return '';
    return tails.reduce((a, b) {
      var i = 0;
      while (i < a.length && i < b.length && a[i] == b[i]) {
        i++;
      }
      return a.substring(0, i);
    });
  }

  /// What comes after the numbers of time [at] in words, which begin [text];
  /// null when they do not.
  static (_LastPart, String)? _numbered(String text, int at) {
    final parts = [at ~/ 3600, at ~/ 60 % 60, at % 60];
    final said = [
      for (var i = 0; i < 3; i++)
        if (parts[i] > 0) i,
    ];
    if (said.isEmpty) said.add(2);
    var rest = text;
    for (final i in said) {
      final m = RegExp('^${i == said.first ? '' : r'\D{2,24}'}${parts[i]}(?!\\d)').firstMatch(rest);
      if (m == null) return null;
      rest = rest.substring(m.end);
    }
    return ((said.last, parts[said.last] == 1), rest);
  }

  /// [text], said at [at], without it.
  String off(String text, int at) {
    final found = _numbered(text, at);
    final unit = found == null ? '' : _units[found.$1] ?? '';
    return unit.isNotEmpty && found!.$2.startsWith(unit) ? found.$2.substring(unit.length).trim() : text;
  }
}

/// When each word of an article made from a transcript is said.
class SaidTimes {
  SaidTimes._(this._words, this._at);

  /// Those of the article kept at [path], as it was made.
  static Future<SaidTimes?> kept(String path) => Isolate.run(() {
        final bytes = File(path).readAsBytesSync();
        if (!path.endsWith('.epub')) return of(utf8.decode(bytes, allowMalformed: true));
        final page = ZipDecoder().decodeBytes(bytes).findFile('OEBPS/article.xhtml')?.readBytes();
        return page == null ? null : of(utf8.decode(page, allowMalformed: true));
      });

  final List<String> _words;
  final List<int> _at;

  /// Those in [html], the article as it was made (see transcriptHtml); null
  /// when it has none: it is no video's, or was made before they were kept.
  static SaidTimes? of(String html) {
    final words = <String>[];
    final at = <int>[];
    for (final m in RegExp(r'<(p|h2) data-at="([\d: ]+)">(.*?)</\1>', dotAll: true).allMatches(html)) {
      final marks = [
        for (final mark in m[2]!.split(' '))
          if (mark.split(':') case [final word, final time]) (int.parse(word), int.parse(time)),
      ];
      if (marks.isEmpty) continue;
      var now = 0;
      for (final (i, word) in plainOfHtml(m[3]!).trim().split(RegExp(r'\s+')).indexed) {
        while (now + 1 < marks.length && marks[now + 1].$1 <= i) {
          now++;
        }
        final plain = _plain(word);
        if (plain.isEmpty) continue;
        words.add(plain);
        at.add(marks[now].$2);
      }
    }
    return words.isEmpty ? null : SaidTimes._(words, at);
  }

  static String _plain(String word) => word.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

  /// When the words that begin [text] are said, in seconds. Where they are
  /// said more than once, the time nearest to [through], how far into the
  /// article they are (0 to 1). Null when they are not said at all.
  int? when(String text, {double through = 0}) {
    final look = [
      for (final word in text.trim().split(RegExp(r'\s+')))
        if (_plain(word) case final plain when plain.isNotEmpty) plain,
    ].take(12).toList();
    if (look.isEmpty) return null;
    final near = through * _words.length;
    int? best;
    for (var i = 0; i + look.length <= _words.length; i++) {
      var k = 0;
      while (k < look.length && _words[i + k] == look[k]) {
        k++;
      }
      if (k == look.length && (best == null || (i - near).abs() < (best - near).abs())) best = i;
    }
    return best == null ? null : _at[best];
  }
}
