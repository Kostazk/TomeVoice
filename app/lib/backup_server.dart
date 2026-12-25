import 'dart:io';

import 'folders.dart' show FolderFile;
import 'sync.dart' show WebDav;

// Backups on a server of the reader's own (WebDAV: a storage box, Nextcloud, a
// NAS), in a folder of theirs there. Nothing outside that folder is read,
// written or deleted.

/// Where on which server the backups go, and as whom. The password is kept
/// apart, with the others (secrets.dart, under [secret]): never in the
/// settings, which a backup carries.
class BackupServer {
  const BackupServer({required this.url, this.user, this.folder = usualFolder});

  final String url;
  final String? user;

  /// Always a folder of its own, never the server's top.
  final String folder;

  static const usualFolder = 'Anagnost';
  static const secret = 'backup';

  /// [typed] as a folder's name, or several, one in another: the usual one
  /// for nothing typed, and none of what would lead out of it.
  static String folderNamed(String typed) {
    final parts = [
      for (final p in typed.split(RegExp(r'[/\\]')))
        if (p.trim() case final name when name.isNotEmpty && name != '.' && name != '..') name,
    ];
    return parts.isEmpty ? usualFolder : parts.join('/');
  }

  /// "cloud.example.org, in Anagnost".
  String get said => '${Uri.tryParse(url)?.host ?? url}, in $folder';

  /// All of its address: "https://cloud.example.org/dav/Anagnost/".
  String get where => '${url.replaceFirst(RegExp(r'/+$'), '')}/$folder/';

  Map<String, Object?> toJson() => {'url': url, if (user != null) 'user': user, 'folder': folder};

  static BackupServer? fromJson(Object? json) {
    if (json is! Map || json['url'] is! String || (json['url'] as String).isEmpty) return null;
    return BackupServer(
      url: json['url'] as String,
      user: json['user'] as String?,
      folder: folderNamed(json['folder'] is String ? json['folder'] as String : ''),
    );
  }
}

/// The backups in the folder of [at]. [close] when done.
class ServerBackups {
  ServerBackups(this.at, String? password)
      : _dav = WebDav(Uri.parse(at.url), user: at.user, password: password);

  final BackupServer at;
  final WebDav _dav;

  void close() => _dav.close();

  /// A file still on its way there: never taken for a backup.
  static const _part = '.part';

  static String _encoded(String path) => path.split('/').map(Uri.encodeComponent).join('/');
  String get _folder => '${_encoded(at.folder)}/';
  String _file(String name) => '$_folder${Uri.encodeComponent(name)}';

  /// Signed in, and the folder there: made when it is not.
  Future<List<FolderFile>> open() async {
    final there = await _dav.files(_folder);
    if (there != null) return there;
    var path = '';
    for (final part in at.folder.split('/')) {
      path = '$path${Uri.encodeComponent(part)}/';
      if (await _dav.files(path) == null) await _dav.folder(path);
    }
    return const [];
  }

  /// [zip] there as [name]. Under another name until the whole of it has
  /// arrived, so that one cut short never looks like a backup.
  Future<void> send(File zip, String name, {void Function(int sent)? onSent}) async {
    await open();
    final size = await zip.length();
    await _dav.upload(_file('$name$_part'), zip, onSent: onSent);
    final there = (await open()).where((f) => f.name == '$name$_part').firstOrNull;
    if (there == null || there.size != size) {
      throw HttpException('Only ${there?.size ?? 0} of $size bytes arrived.');
    }
    await _dav.move(_file('$name$_part'), _file(name));
  }

  /// The backups there, the newest first by its name.
  Future<List<FolderFile>> list() async => [
        for (final f in await open())
          if (f.name.toLowerCase().endsWith('.zip')) f,
      ]..sort((a, b) => madeAt(b).compareTo(madeAt(a)));

  /// What [prune] says of all that is there, deleted, and with it what was
  /// left half sent.
  Future<void> tidy(List<FolderFile> Function(List<FolderFile> files) prune, {required String prefix}) async {
    final there = await open();
    for (final f in [
      ...prune(there),
      for (final f in there)
        if (f.name.startsWith(prefix) && f.name.endsWith(_part)) f,
    ]) {
      await _dav.delete(_file(f.name));
    }
  }

  /// The backup called [name], brought to [to].
  Future<void> fetch(String name, File to, {void Function(int got, int total)? onGot}) =>
      _dav.download(_file(name), to, onGot: onGot);
}

/// When backup [f] was made: by its name, as the server knows only when it
/// was sent there.
DateTime madeAt(FolderFile f) {
  final d = RegExp(r'(\d{4})-(\d\d)-(\d\d)(?:-(\d\d)(\d\d))?\.zip$').firstMatch(f.name);
  if (d == null) return f.modified;
  int n(int group) => int.parse(d[group] ?? '0');
  return DateTime(n(1), n(2), n(3), n(4), n(5));
}
