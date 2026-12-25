import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, HttpException, Platform, SocketException, HandshakeException;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import 'article_browser.dart' show articleOnWifi;
import 'backup.dart';
import 'backup_server.dart';
import 'folders.dart';
import 'keep_alive.dart';
import 'library_store.dart';
import 'prefs.dart';
import 'premium_store.dart';
import 'safe_file.dart' show RestoreGate;
import 'secrets.dart';
import 'speech_service.dart';
import 'sync.dart' show SyncAuthException, passwordMayGo;

/// How often the library backs itself up, into the folder the reader picked,
/// to their own server, or both.
enum BackupEvery {
  off('Off', Duration.zero),
  daily('Daily', Duration(hours: 20)),
  weekly('Weekly', Duration(days: 6, hours: 20));

  const BackupEvery(this.label, this.gap);
  final String label;

  /// The least time between two backups: a little under the day or week,
  /// so a phone opened at about the same time each day backs up each day.
  final Duration gap;

  static BackupEvery byName(String? name) => values.where((e) => e.name == name).firstOrNull ?? off;
}

/// Automatic backups are named apart from the ones saved by hand, which
/// are never deleted to make room.
const autoBackupPrefix = 'Anagnost-auto-backup-';

/// How many automatic backups are kept in the folder.
const autoBackupsKept = 5;

/// "TomeVoice-auto-backup-2026-10-30-0915.zip": in date order by name.
String autoBackupName(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '$autoBackupPrefix${t.year}-${two(t.month)}-${two(t.day)}-${two(t.hour)}${two(t.minute)}.zip';
}

/// Whether a backup is due at [now], the last having been made at [last].
bool backupDue(BackupEvery every, DateTime? last, DateTime now) {
  if (every == BackupEvery.off) return false;
  if (last == null || last.isAfter(now)) return true;
  return now.difference(last) >= every.gap;
}

/// The automatic backups in [files] beyond the newest [keep]; anything
/// else in the folder is left alone.
List<FolderFile> backupsToPrune(List<FolderFile> files, {int keep = autoBackupsKept}) {
  final ours = [
    for (final f in files)
      if (f.name.startsWith(autoBackupPrefix) && f.name.toLowerCase().endsWith('.zip')) f,
  ]..sort((a, b) {
      final byName = b.name.compareTo(a.name);
      return byName != 0 ? byName : b.modified.compareTo(a.modified);
    });
  return ours.length <= keep ? const [] : ours.sublist(keep);
}

/// What an automatic backup leaves out of a library with a secret shelf the
/// reader has not let in (ListeningPrefs.backupSecret): the shelf, its
/// books' folders, and all of its books in each file at the library's top,
/// which goes in written again without them ([swapped]: the library's list,
/// the quotes as a shut shelf shows them, the stats, settings and the
/// rest). The copies kept of files that could not be read stay out whole:
/// anything may be in them. Null when there is no secret shelf.
Future<({List<String> leaveOut, Map<String, String> swapped, int books})?> secretLeftOut(LibraryStore store) async {
  final all = await store.index(all: true);
  if (!all.categories.any((c) => c.secret)) return null;
  final shown = all.withoutSecret();
  final kept = {for (final e in shown.entries) e.id};
  final ids = {for (final e in all.entries) if (!kept.contains(e.id)) e.id};
  final leaveOut = [for (final id in ids) 'books/$id/'];
  final swapped = <String, String>{
    'library.json': jsonEncode({
      'categories': [for (final c in shown.categories) c.toJson()],
      'defaultCategory': shown.defaultCategory,
      'books': [for (final e in shown.entries) e.toJson()],
    }),
  };
  await for (final f in store.root.list()) {
    final name = f.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    if (f is! File || name.startsWith('.') || swapped.containsKey(name)) continue;
    if (name.endsWith('.broken')) {
      leaveOut.add(name);
      continue;
    }
    if (!name.endsWith('.json')) continue;
    final Object? json;
    try {
      json = jsonDecode(await f.readAsString());
    } on Object {
      // Not JSON: nothing here writes one that names a book.
      continue;
    }
    final without = name == 'marks.json' && json is List
        // None of a secret book, nor of a book gone that may have been one
        // (as Saved shows them while a shelf is shut).
        ? [
            for (final m in json)
              if (m is! Map || kept.contains(m['book']) || (!ids.contains(m['book']) && m['left'] != null)) m,
          ]
        : _without(json, ids);
    if (!identical(without, json)) swapped[name] = jsonEncode(without);
  }
  return (leaveOut: leaveOut, swapped: swapped, books: shown.entries.length);
}

/// [json] with each of [ids] taken out, or [json] itself when it names none:
/// what is keyed by one, or by a path into its folder (a cover's), and what
/// is one, or an object naming one in a field of its own (a quote's book,
/// a download's).
Object? _without(Object? json, Set<String> ids) {
  bool names(Object? v) => v is String && (ids.contains(v) || ids.any((id) => v.contains('/books/$id/')));
  bool tells(Object? v) => names(v) || (v is Map && v.values.any(names));
  var changed = false;
  if (json is Map) {
    final out = <String, Object?>{};
    json.forEach((k, v) {
      if (names(k) || tells(v)) {
        changed = true;
        return;
      }
      final w = _without(v, ids);
      changed |= !identical(w, v);
      out['$k'] = w;
    });
    return changed ? out : json;
  }
  if (json is List) {
    final out = <Object?>[];
    for (final v in json) {
      if (tells(v)) {
        changed = true;
        continue;
      }
      final w = _without(v, ids);
      changed |= !identical(w, v);
      out.add(w);
    }
    return changed ? out : json;
  }
  return json;
}

/// Where a backup is on its way to a server, or back: one at a time, in the
/// app's temporary folder.
Directory backupsOnTheWay() => Directory('${Directory.systemTemp.path}/anagnost-backup');
Directory backupsOnTheWayBack() => Directory('${Directory.systemTemp.path}/anagnost-restore');

/// Backs the library up when one is due: on opening the app, and on coming
/// back to it. Uses the backup writer Settings > Back up library uses,
/// without downloaded chapters unless the reader asked for them. It goes to
/// the folder picked, to the reader's own server (backup_server.dart), or to
/// both, each when it is due there.
class AutoBackup {
  AutoBackup._();

  /// What went wrong last time in the folder, for Settings; null when it went
  /// well. [serverProblem] is the server's.
  static final problem = ValueNotifier<String?>(null);
  static final serverProblem = ValueNotifier<String?>(null);

  /// Set while a backup is being written or sent.
  static final running = ValueNotifier<bool>(false);

  /// How much of one has gone to the server, from 0 to 1; null while none is
  /// being sent.
  static final sent = ValueNotifier<double?>(null);

  /// Set while the library is being read for one: what is sent after that is
  /// a file of its own.
  static final _reading = ValueNotifier<bool>(false);

  static AppLifecycleListener? _lifecycle;

  /// When it last could not reach the server: not tried again by itself for
  /// a while, as the app is come back to every few minutes.
  static DateTime? _failed;
  static const _rest = Duration(hours: 1);

  static ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;

  /// Once the library is not being read for a backup.
  static Future<void> idle() {
    if (!_reading.value) return Future.value();
    final done = Completer<void>();
    void heard() {
      if (_reading.value) return;
      _reading.removeListener(heard);
      done.complete();
    }

    _reading.addListener(heard);
    return done.future;
  }

  /// Check a moment after the app opens (once the shelf is up and quiet),
  /// and whenever it comes back. Not in widget tests, which have no folder.
  static void start(LibraryStore store, {Duration after = const Duration(seconds: 10)}) {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    // One the app was closed in the middle of sending.
    unawaited(_clear());
    unawaited(_clear(backupsOnTheWayBack()));
    Future<void>.delayed(after, () => runIfDue(store));
    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(runIfDue(store)));
  }

  static Future<void> _clear([Directory? of]) async {
    try {
      final dir = of ?? backupsOnTheWay();
      if (await dir.exists()) await dir.delete(recursive: true);
    } on Object {
      // Tried again the next time.
    }
  }

  /// A backup, where one is due. To the server only on Wi-Fi ([onWifi]): a
  /// library can be big.
  static Future<bool> runIfDue(
    LibraryStore store, {
    DateTime? now,
    Folders folders = const Folders(),
    Future<bool> Function() onWifi = articleOnWifi,
  }) async {
    // Never of a library being restored (see RestoreGate).
    if (RestoreGate.shut || !Premium.instance.owned) return false;
    final p = _prefs;
    final at = now ?? DateTime.now();
    final every = BackupEvery.byName(p.backupEvery);
    final toServer = p.backupServer != null &&
        backupDue(every, p.lastServerBackup, at) &&
        !(_failed != null && at.difference(_failed!).abs() < _rest) &&
        await onWifi();
    final toFolder = (p.backupFolder != null || p.backupServer == null) && backupDue(every, p.lastBackup, at);
    if (!toServer && !toFolder) return false;
    return backUpNow(store, now: at, folders: folders, toFolder: toFolder, toServer: toServer);
  }

  /// Back up now, into the picked folder and to the server, whichever there
  /// are, keeping the newest few in each. False, with [problem] or
  /// [serverProblem] saying why, when either could not.
  static Future<bool> backUpNow(
    LibraryStore store, {
    DateTime? now,
    Folders folders = const Folders(),
    bool toFolder = true,
    bool toServer = true,
  }) async {
    if (running.value || RestoreGate.shut) return false;
    final p = _prefs;
    final folder = p.backupFolder;
    final server = p.backupServer;
    if (folder == null && server == null) {
      problem.value = 'Choose where the backups go.';
      return false;
    }
    final at = now ?? DateTime.now();
    running.value = true;
    try {
      final inFolder = !toFolder || folder == null || await _toFolder(store, folder, folders, at);
      final onServer = !toServer || server == null || await _toServer(store, server, folders, at);
      return inFolder && onServer;
    } finally {
      running.value = false;
    }
  }

  static Future<bool> _toFolder(LibraryStore store, PickedFolder folder, Folders folders, DateTime at) async {
    try {
      await _write(store, at, (manifest, chapters, leaveOut, swapped) => folders.backUp(folder,
          name: autoBackupName(at), manifest: manifest, includeChapters: chapters, leaveOut: leaveOut, swapped: swapped));
      // Room for the next: the oldest automatic ones go.
      try {
        for (final old in backupsToPrune(await folders.list(folder))) {
          await folders.delete(folder, old.id);
        }
      } on PlatformException {
        // Kept until the next backup tries again.
      }
      _prefs
        ..lastBackup = at
        ..save();
      problem.value = null;
      return true;
    } on PlatformException catch (e) {
      problem.value = e.code == 'FOLDER'
          ? 'Anagnost can no longer write to ${folder.name}. Choose the folder again.'
          : 'The last backup failed: ${e.message ?? e.code}';
      return false;
    } on Object catch (e) {
      problem.value = 'The last backup failed: $e';
      return false;
    }
  }

  static Future<bool> _toServer(LibraryStore store, BackupServer server, Folders folders, DateTime at) async {
    ServerBackups? there;
    var stopped = false;
    final job = KeepAliveJob(
      key: 'backup',
      kind: KeepAliveKind.backup,
      onStop: () {
        stopped = true;
        there?.close();
      },
    );
    try {
      there = await openServer(store, server);
      // Signed in first: nothing is zipped for a server that will not have it.
      await there.open();
      LongJobs.instance.begin(job, hint: false);
      await _clear();
      final zip = File('${backupsOnTheWay().path}/backup.zip');
      await zip.parent.create(recursive: true);
      await _write(store, at, (manifest, chapters, leaveOut, swapped) => folders.backUpToFile(zip.path,
          manifest: manifest, includeChapters: chapters, leaveOut: leaveOut, swapped: swapped));
      final size = await zip.length();
      final whole = size < 1 ? 1 : size;
      sent.value = 0;
      await there.send(zip, autoBackupName(at), onSent: (n) {
        final now = n / whole;
        // Every hundredth: a notification for each part sent is too many.
        if (now < 1 && now - (sent.value ?? 0) < 0.01) return;
        sent.value = now;
        LongJobs.instance.update(job.key, done: (now * 100).round(), total: 100);
      });
      try {
        await there.tidy(backupsToPrune, prefix: autoBackupPrefix);
      } on Object {
        // Kept until the next backup tries again.
      }
      _failed = null;
      _prefs
        ..lastServerBackup = at
        ..save();
      serverProblem.value = null;
      return true;
    } on Object catch (e) {
      _failed = at;
      serverProblem.value = stopped ? 'The last backup to your server was stopped.' : serverSaid(e);
      return false;
    } finally {
      sent.value = null;
      there?.close();
      LongJobs.instance.end(job.key, job: job);
      await _clear();
    }
  }

  /// The backups on [server], signed in with [password], or with the one kept
  /// for it. Throws when that may not be sent there as it is.
  static Future<ServerBackups> openServer(LibraryStore store, BackupServer server, {String? password}) async {
    if (!await passwordMayGo(server.url)) {
      throw const HttpException('The server’s address starts with http://, so your password and books would cross the internet '
          'unencrypted. Use https://.');
    }
    return ServerBackups(server, password ?? (await Secrets.of(store.root))[BackupServer.secret]);
  }

  /// What [e], from a server, is to the reader.
  static String serverSaid(Object e) => switch (e) {
        SyncAuthException() => 'Your server did not take that user name and password.',
        SocketException() || TimeoutException() => 'Your server could not be reached.',
        HandshakeException() => 'Your server’s certificate is not one this phone trusts.',
        HttpException(:final message) => message,
        PlatformException(:final message, :final code) => 'The backup could not be written: ${message ?? code}',
        _ => 'The backup to your server failed: $e',
      };

  /// What goes in a backup made at [at], handed to [write].
  static Future<void> _write(
    LibraryStore store,
    DateTime at,
    Future<Object?> Function(String manifest, bool chapters, List<String> leaveOut, Map<String, String> swapped) write,
  ) async {
    final p = _prefs;
    _reading.value = true;
    try {
      // The places kept in memory go into library.json first (see saveCursor).
      await store.settlePlaces();
      // A secret shelf stays out unless the reader let it in: these are made
      // unasked, and whoever has one can open every book in it.
      final out = p.backupSecret ? null : await secretLeftOut(store);
      final info = BackupInfo(
        format: backupFormat,
        created: at,
        root: store.root.path,
        // Counted as a backup saved by hand counts them.
        books: out?.books ?? (await store.list()).length,
        chapters: p.backupChapters,
        appVersion: await const SpeechService().appVersion(),
      );
      await write(jsonEncode(info.toJson()), p.backupChapters, out?.leaveOut ?? const [], out?.swapped ?? const {});
    } finally {
      _reading.value = false;
    }
  }
}
