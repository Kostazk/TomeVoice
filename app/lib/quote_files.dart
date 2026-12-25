import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'folders.dart';
import 'library_store.dart';
import 'marks.dart';
import 'prefs.dart';
import 'quote_export.dart';
import 'safe_file.dart';

// The reader's quotes as files of their own: one for each article or book
// with any, in a folder they pick, written again by itself whenever its
// quotes change. Plain files that any notes app opens (Obsidian, a text
// editor, a computer the folder is synced to), so that what was kept does not
// live only here.

/// What was written for a book: the file, and what it was written from.
typedef _Written = ({String file, String name, String text, bool plain});

class QuoteFiles {
  QuoteFiles._();

  @visibleForTesting
  QuoteFiles.forTests();

  static final instance = QuoteFiles._();

  /// What went wrong the last time, for Settings; null when it went well.
  final problem = ValueNotifier<String?>(null);

  /// How many files there are, or null before they were looked at.
  final count = ValueNotifier<int?>(null);

  Timer? _soon;
  Future<void>? _running;
  bool _again = false;

  static ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;

  /// A dot-file: the files are this phone's, and a backup carries none.
  static File _state(LibraryStore store) => File('${store.root.path}/.quote_files.json');

  /// Written a moment after the app opens, and whenever a quote changes.
  void start(LibraryStore store) {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    MarkStore.instance.changes.addListener(() => soon(store, const Duration(seconds: 4)));
    soon(store, const Duration(seconds: 12));
  }

  /// Written [after] this, unless something changes again before.
  void soon(LibraryStore store, Duration after) {
    _soon?.cancel();
    if (_prefs.quoteFolder == null) return;
    _soon = Timer(after, () => unawaited(write(store)));
  }

  /// Every file whose quotes are not as it was written from, written. Never
  /// throws: [problem] says what went wrong.
  Future<void> write(LibraryStore store, {Folders folders = const Folders()}) {
    // What changed while it was being written is written after.
    if (_running case final now?) {
      _again = true;
      return now;
    }
    return _running = () async {
      try {
        do {
          _again = false;
          await _write(store, folders);
        } while (_again);
      } finally {
        _running = null;
      }
    }();
  }

  Future<void> _write(LibraryStore store, Folders folders) async {
    final folder = _prefs.quoteFolder;
    if (folder == null || RestoreGate.shut || store.readOnly) return;
    final plain = _prefs.exportPlain;
    final had = await _read(store, folder);
    final now = <String, _Written>{...had};
    try {
      final books = await _quoted(store);
      for (final MapEntry(key: id, value: b) in books.entries) {
        final was = had[id];
        final mark = _digest(exportText([b], plain: plain, spare: true));
        if (was != null && was.text == mark && was.plain == plain) continue;
        final whole = exportText([b], plain: plain, spare: true, source: await _sourceOf(store, id));
        // Over the file there is, unless it is of the other kind.
        final over = was != null && was.plain == plain ? was : null;
        final file = await folders.keep(folder, over?.name ?? quoteFileName(b.title, plain: plain), whole,
            mime: plain ? 'text/plain' : 'text/markdown', over: over?.file);
        if (was != null && over == null) await _drop(folders, folder, was);
        now[id] = (file: file.id, name: file.name, text: mark, plain: plain);
      }
      // One whose quotes are all gone has none to show.
      for (final MapEntry(key: id, value: w) in had.entries) {
        if (books.containsKey(id)) continue;
        await _drop(folders, folder, w);
        now.remove(id);
      }
      problem.value = null;
    } on PlatformException catch (e) {
      problem.value = e.code == 'FOLDER'
          ? 'Anagnost can no longer write to ${folder.name}. Choose the folder again.'
          : 'Your quotes could not be written: ${e.message ?? e.code}';
    } on Object catch (e) {
      problem.value = 'Your quotes could not be written: $e';
    }
    count.value = now.length;
    try {
      await writeSafely(
        _state(store),
        jsonEncode({
          'folder': folder.uri,
          'files': {
            for (final MapEntry(key: id, value: w) in now.entries)
              id: {'file': w.file, 'name': w.name, 'text': w.text, if (w.plain) 'plain': true},
          },
        }),
      );
    } on Object {
      // Written again the next time, over themselves.
    }
  }

  Future<void> _drop(Folders folders, PickedFolder folder, _Written file) async {
    try {
      await folders.delete(folder, file.file);
    } on PlatformException {
      // It was gone already.
    }
  }

  /// What was written to [folder]; nothing for another folder.
  Future<Map<String, _Written>> _read(LibraryStore store, PickedFolder folder) async {
    try {
      final raw = jsonDecode(await _state(store).readAsString()) as Map;
      if (raw['folder'] != folder.uri) return {};
      return {
        for (final MapEntry(:key, :value) in (raw['files'] as Map).entries)
          if (value is Map && value['file'] is String && value['name'] is String)
            '$key': (
              file: value['file'] as String,
              name: value['name'] as String,
              text: '${value['text']}',
              plain: value['plain'] == true,
            ),
      };
    } on Object {
      return {};
    }
  }

  /// Each book with quotes. Those of a secret shelf never, open or shut, nor
  /// of a book gone that may have been on one: these files are for anyone who
  /// opens the folder.
  static Future<Map<String, BookQuotes>> _quoted(LibraryStore store) async {
    final may = await openlyKept(store);
    final entries = {for (final e in await store.list(all: true)) e.id: e};
    final by = <String, List<Mark>>{};
    for (final m in MarkStore.instance.all) {
      if (m.kind == MarkKind.quote && may(m)) (by[m.bookId] ??= []).add(m);
    }
    return {
      for (final MapEntry(key: id, value: quotes) in by.entries)
        id: (
          title: entries[id]?.title ?? quotes.first.bookTitle,
          author: entries[id]?.authorLine ?? '',
          quotes: quotes,
          bookmarks: const [],
          journal: const [],
        ),
    };
  }

  /// Where article [id] is from, and its address; null for a book.
  static Future<({String site, String address})?> _sourceOf(LibraryStore store, String id) async {
    final e = (await store.list(all: true)).where((e) => e.id == id).firstOrNull;
    if (e?.site == null) return null;
    try {
      final address = addressOf((await store.loadLayout(id)).book);
      return address == null ? null : (site: e!.site!, address: address);
    } on Object {
      return null;
    }
  }

  /// Short, and the same for the same words.
  static String _digest(String s) {
    var h = 0xcbf29ce484222325;
    for (final b in utf8.encode(s)) {
      h = (h ^ b) * 0x100000001b3;
    }
    return '${h.toRadixString(36)}-${s.length}';
  }
}

/// Whether a mark is of a book that is not, and was not, on a secret shelf,
/// whether that shelf is open now or not.
Future<bool Function(Mark)> openlyKept(LibraryStore store) async {
  final all = await store.index(all: true);
  final secret = {for (final c in all.categories) if (c.secret) c.id};
  final shelf = {for (final e in all.entries) e.id: e.category};
  return (m) => shelf.containsKey(m.bookId) ? !secret.contains(shelf[m.bookId]) : secret.isEmpty || m.left != null;
}

/// The name of the file of the quotes from [title].
@visibleForTesting
String quoteFileName(String title, {required bool plain}) =>
    exportFileName(title, plain: plain).replaceFirst(' - quotes.', '.');
