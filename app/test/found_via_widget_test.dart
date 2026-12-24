// "Found via" on an article's page, and what the box that saves a thread
// says of it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article_browser.dart';
import 'package:tomevoice_spike/book_screen.dart';
import 'package:tomevoice_spike/found_via.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/speech_service.dart';
import 'package:tomevoice_spike/x_thread.dart';

import 'x_posts.dart';

const _channel = MethodChannel('tomevoice/tts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  final opened = <Object?>[];

  setUp(() {
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    opened.clear();
    tmp = Directory.systemTemp.createTempSync('tv_via');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'openUrl') opened.add(call.arguments);
      return switch (call.method) {
        'listEngines' => [
            {'name': 'com.google.android.tts', 'label': 'Google TTS'},
          ],
        'listVoices' => const [],
        'outputDir' => tmp.path,
        'openUrl' => true,
        _ => null,
      };
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  Future<void> until(WidgetTester tester, Finder found) async {
    for (var i = 0; i < 100 && found.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(found, findsOneWidget);
  }

  testWidgets('an article says where it was found, and its reader can say so', (tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    late LibraryStore store;
    late LibraryEntry entry;
    await tester.runAsync(() async {
      store = LibraryStore(tmp);
      entry = await store.importMade(
        id: '0123456789abcdef',
        name: 'Rice.html',
        bytes: Uint8List.fromList(utf8.encode('<html><body><h1>On rice</h1><p>Rice grows in water, for the most part.</p></body></html>')),
        details: const BookMetadata(title: 'On rice', identifier: 'https://site.test/rice', publisher: 'Site', description: 'From Site'),
      );
      await store.attached;
      await store.noteFoundVia(entry.id, FoundVia('Ada Field on X', Uri.parse('https://x.com/ada/status/1')));
    });
    await tester.pumpWidget(MaterialApp(home: BookScreen(store: store, entry: entry)));
    await until(tester, find.text('Found via Ada Field on X'));
    await tester.tap(find.text('Found via Ada Field on X'));
    await tester.pump(const Duration(milliseconds: 100));
    expect('${opened.single}', contains('https://x.com/ada/status/1'));

    // The page is known for an article's once it has been read.
    await until(tester, find.byTooltip('Article options'));
    for (var i = 0; i < 100 && find.text('Found via…').evaluate().isEmpty; i++) {
      await tester.tap(find.byTooltip('Article options'));
      // One frame for the menu to come, the next for it to be all there.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      if (find.text('Found via…').evaluate().isNotEmpty) break;
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await tester.tap(find.text('Found via…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(find.byKey(const Key('via-words')), 'Maria');
    await tester.tap(find.text('Save'));
    await until(tester, find.text('Found via Maria'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the box that saves a thread says how much of it there is', (tester) async {
    final a = xArticle(threadOf([
      post('1', 'The old mill has stood by the river for years.'),
      post('2', 'And it still turns.', to: '1'),
    ])).saying('It comes by way of FxTwitter.');
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showArticlePreview(context, a, null, a.url),
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('A thread of 2 posts.\nIt comes by way of FxTwitter.'), findsOneWidget);
    expect(find.textContaining('only the start'), findsNothing);
  });
}
