// A folder is taken away whole, though something is still writing into it:
// an article removed right after it was saved, while its page is still looked
// through for a recording.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/safe_file.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('tv_folder'));
  tearDown(() async {
    await safeWritesSettled();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('a folder goes while it is written into, with what came meanwhile', () async {
    final dir = Directory('${tmp.path}/book/img')..createSync(recursive: true);
    for (var i = 0; i < 400; i++) {
      File('${dir.path}/$i').writeAsStringSync('$i');
    }
    final book = dir.parent;
    var over = false;
    Future<void> writer(int n) async {
      final since = Stopwatch()..start();
      for (var i = 0; since.elapsedMilliseconds < 150; i++) {
        try {
          await File('${book.path}/note-$n-$i').writeAsString('noted');
        } on FileSystemException {
          // It has gone.
        }
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      over = true;
    }

    final writers = [for (var n = 0; n < 4; n++) writer(n)];
    await deleteFolder(book);
    await Future.wait(writers);
    expect((over, book.existsSync()), (true, false));
  });

  test('one that is not there is no fault', () async {
    await deleteFolder(Directory('${tmp.path}/none'));
    expect(tmp.existsSync(), isTrue);
  });
}
