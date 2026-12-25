/// The groups To read and Started are laid out in: what is short, essays,
/// papers, videos and books; and what is being read now, and what was left off.
library;

import 'package:tomevoice_document/tomevoice_document.dart' show SourceKind;

import 'academic.dart' show bookWords;
import 'library_store.dart' show LibraryEntry;

/// What kind of reading something is, in the order the groups come in.
enum SaveKind {
  short('Short'),
  essay('Essays'),
  paper('Papers'),
  video('Videos'),
  book('Books');

  const SaveKind(this.label);

  /// Its group's name.
  final String label;

  static SaveKind? named(Object? name) => values.where((k) => k.name == name).firstOrNull;
}

/// Fewer words than this are short: ten minutes of listening, at the 165 a
/// minute the times on the tiles go by. The speed the reader listens at does
/// not count: nothing changes group with it.
const shortWords = 1650;

/// A thread is short however many posts it has; what is longer than half an
/// hour on X is an essay put up there.
const _threadWords = 5000;

/// What kind [e] is: the one its reader put it in; else by what it is, and
/// only then by its length. [papers] says of a site whether what it has is
/// papers, where the reader has moved something from it. [article]: it is
/// from a page, or pasted.
SaveKind kindOf(LibraryEntry e, {Map<String, bool> papers = const {}, bool article = false}) {
  if (e.kind case final own?) return own;
  final page = article || e.site != null;
  if (e.isWeb || e.isAudiobook || (!page && _books.contains(e.source))) return SaveKind.book;
  // One kept from YouTube before the app knew it for a video is one too.
  if (e.video != null || e.site == 'YouTube') return SaveKind.video;
  if (e.site == 'X') return e.wordCount < _threadWords ? SaveKind.short : SaveKind.essay;
  if (papers[e.site] ?? e.paper ?? false) return SaveKind.paper;
  // A scan not read yet says nothing of its length.
  if (!page && (e.wordCount == 0 || e.wordCount >= bookWords)) return SaveKind.book;
  return e.wordCount < shortWords ? SaveKind.short : SaveKind.essay;
}

/// Whether the group [e] goes in is its reader's to change: while it is
/// still to read, and not a web novel or an audiobook, which are books
/// whatever is said of them.
bool groupable(LibraryEntry e) => !e.finished && e.progress <= 0 && !e.isWeb && !e.isAudiobook;

/// The formats that only books come in.
const _books = {SourceKind.epub, SourceKind.mobi, SourceKind.fb2, SourceKind.comic, SourceKind.djvu};

/// Whether moving [e] to [to] says something of the site it is from: that
/// what it has is papers, or is not. Between the short and the essays it is
/// a matter of this one's length; X has everything, and so has where
/// videos are.
bool tellsOfSite(LibraryEntry e, SaveKind from, SaveKind to) =>
    e.site != null &&
    e.site != 'X' &&
    from != SaveKind.video &&
    to != SaveKind.book &&
    from != to &&
    (from == SaveKind.paper || to == SaveKind.paper);

/// What was opened within this long is being read now.
const readingNow = Duration(days: 14);

/// Whether [e], begun, was left off: not opened for two weeks.
bool leftOff(LibraryEntry e, DateTime now) => now.difference(e.lastTouched) > readingNow;

/// A group of a page: its name, and what is in it.
typedef SaveGroup = ({String id, String name, List<LibraryEntry> books});

/// [books], in the order they are in, by [kind]; empty when they are all of
/// one, which needs no groups.
List<SaveGroup> groupsByKind(List<LibraryEntry> books, SaveKind Function(LibraryEntry) kind) {
  final of = <SaveKind, List<LibraryEntry>>{};
  for (final e in books) {
    (of[kind(e)] ??= []).add(e);
  }
  if (of.length < 2) return const [];
  return [
    for (final k in SaveKind.values)
      if (of[k] case final some?) (id: k.name, name: k.label, books: some),
  ];
}

/// [books], begun, as what is being read now and what was left off; empty
/// when it is all the one or the other.
List<SaveGroup> groupsByRecency(List<LibraryEntry> books, DateTime now) {
  final left = [for (final e in books) if (leftOff(e, now)) e];
  if (left.isEmpty || left.length == books.length) return const [];
  return [
    (id: 'now', name: 'Reading now', books: [for (final e in books) if (!leftOff(e, now)) e]),
    (id: 'left', name: 'Left off', books: left),
  ];
}
