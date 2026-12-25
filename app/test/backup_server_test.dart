// Backups on a server of the reader's own: in a folder of theirs, whole or not
// there at all, the oldest going, nothing else there touched, and brought
// back as they were. The server is one on this computer.
//
// No test binding here: with one, every HttpClient answers 400.

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/backup_server.dart';
import 'package:tomevoice_spike/sync.dart';

import 'support/webdav_server.dart';

void main() {
  late Directory tmp;
  late WebDavTestServer server;
  late ServerBackups there;
  late File zip;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tv_backup_server');
    server = await WebDavTestServer.start();
    there = ServerBackups(BackupServer(url: '${server.root}', user: 'reader', folder: 'Reading things/Anagnost'), 'secret');
    final r = Random(7);
    zip = File('${tmp.path}/b.zip')..writeAsBytesSync([for (var i = 0; i < 300000; i++) r.nextInt(256)]);
  });

  tearDown(() async {
    there.close();
    await server.close();
    tmp.deleteSync(recursive: true);
  });

  test('one goes to its own folder there, made for it, and comes back as it was', () async {
    final sent = <int>[];
    await there.send(zip, 'Anagnost-auto-backup-2026-12-25-0915.zip', onSent: sent.add);
    expect(server.files.keys, ['/dav/Reading things/Anagnost/Anagnost-auto-backup-2026-12-25-0915.zip']);
    // Of what it was given nothing is so much as looked at but the folder.
    expect(server.requests.where((r) => !r.contains(' /dav/Reading things/')), isEmpty);
    expect(sent.last, 300000);
    expect(sent.length, greaterThan(1), reason: 'read as it goes, not all at once');

    final back = File('${tmp.path}/back.zip');
    (int, int)? got;
    await there.fetch('Anagnost-auto-backup-2026-12-25-0915.zip', back, onGot: (n, of) => got = (n, of));
    expect(got, (300000, 300000));
    expect(back.readAsBytesSync(), zip.readAsBytesSync());
  });

  test('one that did not arrive whole is never called a backup', () async {
    server.keeps = 1000;
    await expectLater(there.send(zip, 'Anagnost-auto-backup-2026-12-25-0915.zip'),
        throwsA(isA<HttpException>().having((e) => e.message, 'said', contains('1000 of 300000'))));
    expect(await there.list(), isEmpty);
    // What was left of it goes with the next.
    server.keeps = null;
    await there.send(zip, 'Anagnost-auto-backup-2026-12-26-0915.zip');
    await there.tidy((_) => const [], prefix: 'Anagnost-auto-backup-');
    expect(server.files.keys, ['/dav/Reading things/Anagnost/Anagnost-auto-backup-2026-12-26-0915.zip']);
  });

  test('they are listed the newest first, by name; nothing outside the folder is touched', () async {
    await there.open();
    const mine = '/dav/Reading things/Anagnost/';
    server.files.addAll({
      '/dav/photos.zip': 'mine',
      '/dav/Reading things/thesis.zip': 'mine',
      '${mine}Anagnost-backup-2026-12-24.zip': 'by hand',
      '${mine}Anagnost-auto-backup-2026-12-20-0900.zip': 'old',
      '${mine}Anagnost-auto-backup-2026-12-25-2130.zip': 'new',
      '${mine}notes.txt': 'mine',
    });
    expect([for (final f in await there.list()) f.name], [
      'Anagnost-auto-backup-2026-12-25-2130.zip',
      'Anagnost-backup-2026-12-24.zip',
      'Anagnost-auto-backup-2026-12-20-0900.zip',
    ]);
    expect(madeAt((await there.list()).first), DateTime(2026, 12, 25, 21, 30));
    server.requests.clear();
    await there.tidy((all) => [for (final f in all) if (f.name.contains('12-20')) f], prefix: 'Anagnost-auto-backup-');
    expect(server.requests.where((r) => r.startsWith('DELETE')), ['DELETE ${mine}Anagnost-auto-backup-2026-12-20-0900.zip']);
    expect(server.files.keys, containsAll(['/dav/photos.zip', '/dav/Reading things/thesis.zip', '${mine}notes.txt']));
  });

  test('a wrong password is said, and nothing is sent', () async {
    final wrong = ServerBackups(there.at, 'not it');
    addTearDown(wrong.close);
    await expectLater(wrong.send(zip, 'x.zip'), throwsA(isA<SyncAuthException>()));
    expect(server.requests.where((r) => r.startsWith('PUT')), isEmpty);
  });

  test('always a folder of its own, however it is typed', () {
    expect(BackupServer.folderNamed(''), 'Anagnost');
    expect(BackupServer.folderNamed(' / '), 'Anagnost');
    expect(BackupServer.folderNamed('../..'), 'Anagnost');
    expect(BackupServer.folderNamed('/Backups/../phone/'), 'Backups/phone');
    final at = BackupServer.fromJson({'url': 'https://storage.example.org', 'user': 'me'})!;
    expect((at.folder, at.said), ('Anagnost', 'storage.example.org, in Anagnost'));
    expect(BackupServer.fromJson(at.toJson())!.toJson(), at.toJson());
    // The screen says all of it, before anything is sent.
    expect(at.where, 'https://storage.example.org/Anagnost/');
    expect(BackupServer(url: 'https://storage.example.org/given/', folder: BackupServer.folderNamed('Backups/phone')).where,
        'https://storage.example.org/given/Backups/phone/');
    expect(BackupServer.fromJson(null), isNull);
  });
}
