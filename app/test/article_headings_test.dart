// An article's page lists its headings between its summary and its journal,
// in place of the chapters at its foot; one opens the article there.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article_headings.dart';
import 'package:tomevoice_spike/book_screen.dart';
import 'package:tomevoice_spike/chapter_finder.dart' show ChapterRow;
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/speech_service.dart';

const _channel = MethodChannel('tomevoice/tts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() {
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    tmp = Directory.systemTemp.createTempSync('tv_headings');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      return switch (call.method) {
        'listEngines' => [
            {'name': 'com.google.android.tts', 'label': 'Google TTS'},
          ],
        'listVoices' => const [],
        'outputDir' => tmp.path,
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

  String para(int n) => '<p>${[for (var s = 0; s < 3; s++) 'Paragraph $n sentence $s has words.'].join(' ')}</p>';

  Future<(LibraryStore, LibraryEntry)> article(String body, {String title = 'On rice'}) async {
    final store = LibraryStore(tmp);
    final entry = await store.importMade(
      id: '0123456789abcdef',
      name: 'Rice.html',
      bytes: Uint8List.fromList(utf8.encode('<html><body><h1>On rice</h1>$body</body></html>')),
      details: BookMetadata(
        title: title,
        identifier: 'https://site.test/rice',
        publisher: 'Site',
        description: 'From Site',
      ),
    );
    await store.attached;
    return (store, entry);
  }

  test('a short article’s own headings, its title aside', () async {
    final (store, entry) = await article('${para(1)}<h2>The first field</h2>${para(2)}<h3>Water</h3>${para(3)}');
    final l = await store.loadLayout(entry.id);
    expect(l.chapters, hasLength(1));
    final headings = articleHeadings(l);
    expect([for (final h in headings) h.text], ['The first field', 'Water']);
    expect([for (final h in headings) l.units[h.unit].text], ['The first field', 'Water']);
    expect(articleHeadings(l, titles: ['Water']), hasLength(1));
  });

  test('the heading an article opens with is a name of it', () async {
    final (store, entry) = await article('${para(1)}<h2>The first field</h2>${para(2)}', title: 'How rice came to the plain');
    expect([for (final h in articleHeadings(await store.loadLayout(entry.id))) h.text], ['The first field']);
  });

  test('the names written for the parts of one with none', () async {
    final long = [for (var p = 0; p < 200; p++) para(p)].join();
    final (store, entry) = await article(long);
    expect(articleHeadings(await store.loadLayout(entry.id)), isEmpty);
    final book = (await store.loadLayout(entry.id)).book;
    final parts = articleParts(book, article: true);
    final names = [for (var i = 0; i < parts.length; i++) 'Name $i'];
    await store.keepArticleParts(entry.id, [for (var i = 0; i < parts.length; i++) parts[i].called(names[i])]);
    await store.nameArticleParts(entry.id);
    final named = await store.loadLayout(entry.id);
    expect([for (final h in articleHeadings(named)) h.text], names);
  });

  testWidgets('a long list opens out, and each says where it is', (tester) async {
    int? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ArticleHeadingsSection(
            headings: [for (var i = 0; i < 12; i++) (text: 'Heading $i', unit: i * 10)],
            onPick: (unit) => picked = unit,
          ),
        ),
      ),
    ));
    expect(find.text('Heading 7'), findsOneWidget);
    expect(find.text('Heading 8'), findsNothing);
    await tester.ensureVisible(find.text('Show all 12'));
    await tester.tap(find.text('Show all 12'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Show all'), findsNothing);
    await tester.ensureVisible(find.text('Heading 11'));
    await tester.tap(find.text('Heading 11'));
    expect(picked, 110);
  });

  testWidgets('on the article’s page, which leaves out what is said of books', (tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    late LibraryStore store;
    late LibraryEntry entry;
    await tester.runAsync(() async =>
        (store, entry) = await article('${para(1)}<h2>The first field</h2>${para(2)}<h3>Water</h3>${para(3)}'));
    await tester.pumpWidget(MaterialApp(home: BookScreen(store: store, entry: entry)));
    for (var i = 0; i < 100 && find.text('Contents').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Contents'), findsOneWidget);
    expect(find.text('Water'), findsOneWidget);
    expect(find.text('On rice'), findsOneWidget);
    for (final gone in ['Journal', 'Chapters', 'VOICE FOR THIS BOOK', 'Set a day to finish by', 'Add tags', 'HTML']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    // What can still be changed is in the menu.
    await tester.tap(find.byTooltip('Article options'));
    await tester.pump(const Duration(milliseconds: 600));
    for (final kept in ['Open the original', 'Write in the journal']) {
      expect(find.text(kept), findsOneWidget, reason: kept);
    }
    expect(find.text('Voice…'), findsNothing, reason: 'an article is read in the voice of its language');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('read, its title has the bar’s room, and one menu the rest', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    late ReadingLayout l;
    await tester.runAsync(() async {
      final (store, entry) = await article('${para(1)}<h2>The first field</h2>${para(2)}<h3>Water</h3>${para(3)}');
      l = await store.loadLayout(entry.id);
    });
    await tester.pumpWidget(MaterialApp(home: ReaderScreen(layout: l)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('SITE'), findsOneWidget, reason: 'where it is from, not what file it is');
    for (final gone in ['Search', 'Bookmark this page']) {
      expect(find.byTooltip(gone), findsNothing, reason: gone);
    }
    expect(find.byTooltip('Reading settings'), findsOneWidget);
    await tester.tap(find.byTooltip('More'));
    // One frame for the menu to come, the next for it to be all there.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (final kept in ['Search', 'Bookmark this page', 'Bookmarks', 'Open the original']) {
      expect(find.text(kept), findsOneWidget, reason: kept);
    }
    await tester.tap(find.text('Contents'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 1));
    expect(find.descendant(of: find.byType(ChapterRow), matching: find.text('Water')), findsOneWidget);
    expect(find.text('2 HEADINGS'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('one with no headings has no Contents to open', (tester) async {
    late ReadingLayout l;
    await tester.runAsync(() async {
      final (store, entry) = await article('${para(1)}${para(2)}');
      l = await store.loadLayout(entry.id);
    });
    await tester.pumpWidget(MaterialApp(home: ReaderScreen(layout: l)));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Search'), findsOneWidget);
    expect(find.text('Contents'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('one picked is where the article then is, listened to or not, with a way back', (tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    Future<void> until(Future<bool> Function() ready) async {
      for (var i = 0; i < 200; i++) {
        final done = await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return ready();
        });
        await tester.pump(const Duration(milliseconds: 50));
        if (done!) return;
      }
      fail('never came');
    }

    late LibraryStore store;
    late LibraryEntry entry;
    late ReadingLayout l;
    await tester.runAsync(() async {
      (store, entry) = await article(
          [for (var p = 0; p < 12; p++) '${para(p)}${p == 8 ? '<h2>Water</h2>' : ''}'].join());
      l = await store.loadLayout(entry.id);
      await store.saveCursor(entry.id, cursorOf(l.units[4]), 0.1);
      await store.markListened(entry.id);
    });
    final water = articleHeadings(l).single.unit;
    Future<int> place() async => l.unitForCursor(await store.cursorFor(entry.id), saved: true);
    await tester.pumpWidget(MaterialApp(home: BookScreen(store: store, entry: entry)));
    await until(() async => find.text('Water').evaluate().isNotEmpty);
    await tester.tap(find.text('Water'));
    await until(() async => await place() == water);
    await until(() async => find.text('Go back').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Go back'));
    await until(() async => await place() == 4);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
