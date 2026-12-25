// The quotes as files: one for each article or book with any, written over as
// its quotes change, gone with the last of them, and never a secret shelf's.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/folders.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/quote_files.dart';

const _channel = MethodChannel('tomevoice/tts');
const _folder = PickedFolder('content://tree/quotes', 'Quotes');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late LibraryStore store;
  late QuoteFiles files;
  late Map<String, ({String name, String text})> inFolder;
  late int writes;
  var shut = false;

  setUp(() async {
    ListeningPrefs.reset();
    MarkStore.instance.reset();
    tmp = Directory.systemTemp.createTempSync('tomevoice_quotes');
    store = LibraryStore(tmp);
    await MarkStore.instance.attach(tmp);
    files = QuoteFiles.forTests();
    inFolder = {};
    writes = 0;
    shut = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      final args = call.arguments is Map ? Map<String, Object?>.from(call.arguments as Map) : const <String, Object?>{};
      switch (call.method) {
        case 'keepInFolder':
          if (shut) throw PlatformException(code: 'FOLDER', message: 'gone');
          writes++;
          final over = args['over'] as String?;
          // One that is there no more is made again.
          final id = over != null && inFolder.containsKey(over) ? over : 'doc:$writes';
          final name = inFolder[id]?.name ?? args['name']! as String;
          inFolder[id] = (name: name, text: args['text']! as String);
          return {'id': id, 'name': name};
        case 'deleteFromFolder':
          inFolder.remove(args['id']);
          return null;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    MarkStore.instance.reset();
    ListeningPrefs.reset();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  Future<LibraryEntry> article(String id, String title) => store.importMade(
        id: id,
        name: '$title.txt',
        bytes: Uint8List.fromList(utf8.encode('The mill stood by the river. It still turns.')),
        details: BookMetadata(
          title: title,
          authors: const ['Ada Field'],
          publisher: 'Aeon',
          identifier: 'https://aeon.example/$id',
          description: 'From Aeon',
        ),
      );

  Future<Mark> quote(LibraryEntry e, String text, {String? note, String? chapter}) => MarkStore.instance.add(
        bookId: e.id,
        bookTitle: e.title,
        kind: MarkKind.quote,
        at: ReadingCursor.zero,
        text: text,
        note: note,
        chapter: chapter,
      );

  test('one for each article, written over as its quotes change, and gone with the last', () async {
    final mill = await article('00000000000000b1', 'The Mill: a History');
    final other = await article('00000000000000b2', 'Another');
    final first = await quote(mill, 'It still turns.', note: 'Good.');
    await files.write(store);
    expect(inFolder, isEmpty, reason: 'no folder was picked');

    ListeningPrefs.memory.quoteFolder = _folder;
    await files.write(store);
    expect(inFolder.values.single.name, 'The Mill a History.md');
    expect(
      inFolder.values.single.text,
      '# The Mill: a History\n\n*Ada Field*\n\n[Aeon](https://aeon.example/00000000000000b1)\n\n> It still turns.\n\n- Note: Good.\n',
    );
    await files.write(store);
    expect(writes, 1, reason: 'nothing changed');

    await quote(mill, 'The mill stood by the river.');
    await quote(other, 'It still turns.');
    await files.write(store);
    expect((writes, inFolder.length, files.count.value), (3, 2, 2));
    expect(inFolder['doc:1']!.text, contains('> The mill stood by the river.'));

    // Moved away by hand: it is there again once its quotes change.
    inFolder.remove('doc:1');
    await MarkStore.instance.update(first.withNote('Very good.'));
    await files.write(store);
    expect(inFolder.values.where((f) => f.name == 'The Mill a History.md').single.text, contains('Very good.'));

    for (final m in MarkStore.instance.forBook(other.id)) {
      await MarkStore.instance.remove(m.id);
    }
    await files.write(store);
    expect([for (final f in inFolder.values) f.name], ['The Mill a History.md']);
  });

  test('as plain text, in place of the Markdown', () async {
    final mill = await article('00000000000000b1', 'The Mill');
    await quote(mill, 'It still turns.', chapter: 'After');
    ListeningPrefs.memory.quoteFolder = _folder;
    await files.write(store);
    ListeningPrefs.memory.exportPlain = true;
    await files.write(store);
    expect(inFolder.values.single.name, 'The Mill.txt');
    expect(inFolder.values.single.text,
        'The Mill\nAda Field\nAeon: https://aeon.example/00000000000000b1\n\nAfter\n\n“It still turns.”\n');
  });

  test('none of a secret shelf, open or shut', () async {
    final mill = await article('00000000000000b1', 'The Mill');
    await quote(mill, 'It still turns.');
    addTearDown(() => LibraryStore.secretOpen.value = false);
    final secret = await store.addCategory('Hidden', secret: true);
    await store.moveBooks({mill.id}, secret.id);
    ListeningPrefs.memory.quoteFolder = _folder;
    for (final open in [false, true]) {
      LibraryStore.secretOpen.value = open;
      await files.write(store);
      expect(inFolder, isEmpty, reason: 'open: $open');
    }
  });

  test('a folder taken away is said, and written to again once picked', () async {
    final mill = await article('00000000000000b1', 'The Mill');
    await quote(mill, 'It still turns.');
    ListeningPrefs.memory.quoteFolder = _folder;
    shut = true;
    await files.write(store);
    expect(files.problem.value, contains('can no longer write to Quotes'));
    shut = false;
    await files.write(store);
    expect((files.problem.value, inFolder.length), (null, 1));
  });
}
