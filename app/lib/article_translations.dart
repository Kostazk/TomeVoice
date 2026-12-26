import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show ChangeNotifier;

import 'deepl.dart';
import 'keep_alive.dart';
import 'library_store.dart';
import 'safe_file.dart';
import 'translated_text.dart';

/// Whether whoever has the library [idx] seems to read [language]: the phone
/// is in it, or a few things in the library are, besides [except].
bool readerReads(String language, LibraryIndex idx, {String? except}) =>
    PlatformDispatcher.instance.locales.any((l) => l.languageCode == language) ||
    idx.entries.where((e) => e.id != except && e.language?.split(RegExp('[-_]')).first == language).length >= 3;

/// The articles being put into English by [DeepL], as their reader asked:
/// one after another, each kept as it comes, so that one that is stopped or
/// fails goes on from there.
class ArticleTranslations extends ChangeNotifier {
  ArticleTranslations(this._deepl);

  static final instance = ArticleTranslations(DeepL.instance);
  static const _keepKey = 'translation';

  final DeepL _deepl;
  final _asked = <String>[];
  final _problems = <String, String>{};
  Future<void>? _running;
  String? _active;
  int _percent = 0;

  bool isTranslating(String id) => _asked.contains(id);

  /// How [id]'s stands, while it is asked for.
  String phaseOf(String id) => id != _active
      ? 'Its translation waits its turn.'
      : _percent == 0
          ? 'Translating…'
          : 'Translating: $_percent%';

  /// Why there is none of [id], when that was asked for and failed.
  String? problemOf(String id) => _problems[id];

  /// [entry] put into English. Done when all that were asked for are.
  Future<void> translate(LibraryStore store, LibraryEntry entry) {
    _problems.remove(entry.id);
    if (RestoreGate.shut || store.readOnly) {
      _problems[entry.id] = const RestoreInProgress().toString();
      notifyListeners();
      return Future.value();
    }
    if (!_asked.contains(entry.id)) _asked.add(entry.id);
    notifyListeners();
    return _running ??= _all(store).whenComplete(() => _running = null);
  }

  /// No more of [id], for now: what there is of it is kept.
  void stop(String id) {
    if (_asked.remove(id)) notifyListeners();
  }

  Future<void> _all(LibraryStore store) async {
    LongJobs.instance.begin(KeepAliveJob(
      key: _keepKey,
      kind: KeepAliveKind.translation,
      onStop: () => _asked.toList().forEach(stop),
      onHold: () => _asked.toList().forEach(stop),
    ));
    try {
      while (_asked.isNotEmpty) {
        final id = _asked.first;
        _active = id;
        _percent = 0;
        notifyListeners();
        try {
          final entry = (await store.index(all: true)).entries.where((e) => e.id == id).firstOrNull;
          if (entry != null && !await _one(store, entry)) continue; // Stopped.
        } on DeepLProblem catch (e) {
          _problems[id] = e.message;
        } on Object catch (e) {
          _problems[id] = '$e';
        }
        _asked.remove(id);
      }
    } finally {
      _active = null;
      LongJobs.instance.end(_keepKey);
      notifyListeners();
    }
  }

  /// Whether [entry] is all there now; not when it was stopped.
  Future<bool> _one(LibraryStore store, LibraryEntry entry) async {
    final id = entry.id;
    final book = (await store.loadLayout(id)).book;
    final kept = store.translationOf(id);
    if (kept?.done ?? false) return true;
    final from = kept?.from ?? foreignLanguage(book);
    if (from == null) throw const DeepLProblem('This article seems to be in English.');
    final said = {...?kept?.said};
    final left = ArticleTranslation(from: from, said: said).left(book);
    // Counted as DeepL counts: by characters, however they are written.
    final all = left.fold(0, (n, t) => n + t.runes.length);
    if (all > 0) {
      final (:used, :most) = await _deepl.refreshUsage();
      if (most > 0 && most - used < all) {
        throw DeepLProblem('This needs ${inThousands(all)} characters, and your DeepL plan has '
            '${most > used ? inThousands(most - used) : 'none'} left this month.');
      }
    }
    var sent = 0;
    final pieces = <String, List<String>>{};
    for (final batch in translationBatches(left)) {
      if (!_asked.contains(id)) return false;
      final answers = await _deepl.translate([for (final p in batch) p.text], from: from, about: entry.ownTitle ?? entry.title);
      for (final (i, p) in batch.indexed) {
        final of = pieces.putIfAbsent(p.of, () => [])..add(answers[i].isEmpty ? p.text : answers[i]);
        if (of.length == p.pieces) said[p.of] = of.join(' ');
        sent += p.text.runes.length;
      }
      // Not for an article removed meanwhile.
      if (!await Directory(store.bookDir(id)).exists()) return true;
      await store.keepTranslation(id, ArticleTranslation(from: from, said: said));
      _percent = (100 * sent / all).round().clamp(1, 99);
      LongJobs.instance.update(_keepKey, text: phaseOf(id));
      notifyListeners();
    }
    if (!_asked.contains(id)) return false;
    await store.keepTranslation(id, ArticleTranslation(from: from, said: said, done: true));
    return true;
  }
}
