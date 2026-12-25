// What a writer set apart (a list, a quotation, a box, a table) on the scroll
// and on the pages: in from the text, nothing of it lost or cut, whatever the
// size of the screen and the type.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article.dart';
import 'package:tomevoice_spike/paged_view.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/reader_text.dart';
import 'package:tomevoice_spike/scheduler.dart';
import 'package:tomevoice_spike/set_apart.dart';

import 'article_pages.dart';

const _channel = MethodChannel('tomevoice/tts');

ReadingLayout _mills() => ReadingLayout.build(
      parseTextString(
        extractArticle(millsPage, url: Uri.parse('https://almanac.example/mills')).html,
        id: 'mills',
        filename: 'mills.html',
        kind: SourceKind.html,
      ),
      displayOnly: true,
    );

PageLook _look({double size = 19, bool indent = false, bool justify = false, double margin = 24}) => PageLook(
      text: TextStyle(fontSize: size, height: 1.5, color: Colors.black),
      heading: TextStyle(fontSize: size * 1.2, color: Colors.black),
      chapterHeading: TextStyle(fontSize: size * 1.5, color: Colors.brown),
      title: TextStyle(fontSize: size * 1.5, color: Colors.brown),
      label: const TextStyle(fontSize: 11, color: Colors.brown),
      status: const TextStyle(fontSize: 10, color: Colors.grey),
      accent: Colors.brown,
      sentenceWash: Colors.yellow,
      wordWash: Colors.orange,
      textScaler: TextScaler.noScaling,
      justify: justify,
      indent: indent,
      margin: margin,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final layout = _mills();
  int itemOf(String start) => layout.items.indexWhere((i) => i.block?.text.startsWith(start) ?? false);

  group('how an item is set apart:', () {
    final look = _look();
    Apart? of(String start, {PageLook? on}) => apartOf(layout, itemOf(start), on ?? look, 360);

    test('a plain paragraph is not', () {
      expect(of('Old millers'), isNull);
      expect(of('From the sails'), isNull);
    });

    test('a list within a list stands further in, and the items of one stand together', () {
      final one = of('looked at the sky')!, within = of('full cloth for')!, four = of('listened')!;
      expect(within.start, greaterThan(one.start));
      expect(four.start, one.start);
      expect(one.gap, lessThan(four.gap));
      expect((one.mark, one.boxed, one.quoteAt), ('1.', false, null));
    });

    test('a box opens with its name and closes with its last item', () {
      final name = of('Key points')!, first = of('The sails face')!, last = of('A mill stops')!;
      expect((name.title, name.opens, name.closes, name.runsOn), (true, true, false, true));
      expect((first.opens, first.closes, first.runsOn), (false, false, true));
      expect((last.closes, last.runsOn), (true, false));
      expect(first.end, greaterThan(0));
      expect(of('Note: None')!.opens && of('Note: None')!.closes, isTrue);
    });

    test('the line beside a quotation goes on between its paragraphs', () {
      final first = of('When they whisper')!, last = of('I have run')!;
      expect((first.quoteAt, first.quoteOn, last.quoteOn), (0, true, false));
    });

    test('paragraphs with no space between them still leave some round it', () {
      final close = _look(indent: true);
      expect(of('looked at the sky', on: close)!.over, greaterThan(0));
      expect(of('looked at the sky')!.over, 0);
      expect(of('listened', on: close)!.gap, greaterThan(paragraphGap(close)));
      expect(indentedAt(layout, itemOf('looked at the sky')), isFalse);
      expect(indentedAt(layout, itemOf('A gale fills')), isFalse, reason: 'after a table');
      expect(indentedAt(layout, itemOf('When they whisper')), isFalse);
      expect(indentedAt(layout, itemOf('I have run')), isTrue, reason: 'a paragraph of the same quotation');
      expect(of('Wind ', on: close)!.over, greaterThan(0));
      expect(indentedAt(layout, itemOf('Old millers')), isTrue);
    });
  });

  test('a table fits its column, its numbers under one another', () {
    final cells = layout.items[itemOf('Wind ')].block!.look;
    for (final width in [120.0, 260.0, 900.0]) {
      final t = LaidTable(cells, _look(size: 24), width, rtl: false);
      expect(t.numbers, [false, false, true]);
      final across = t.widths.fold(0.0, (a, b) => a + b);
      expect(across, lessThanOrEqualTo(width));
      expect(t.tops, hasLength(5));
      t.dispose();
    }
  });

  group('on pages', () {
    late PagedController controller;

    Future<void> pump(WidgetTester tester, PageLook look, {TextDirection direction = TextDirection.ltr}) async {
      controller = PagedController();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PagedBook(
            key: UniqueKey(),
            layout: layout,
            look: look,
            controller: controller,
            startUnit: 0,
            marked: ValueNotifier<int>(-1),
            word: ValueNotifier<WordMark>(WordMark.none),
            chapterName: (c) => 'One',
            onPage: (unit, {required byHand}) {},
            onTapMiddle: () {},
            onHold: (item, offset) {},
            pictureOf: (block, size) => SizedBox.fromSize(size: size),
            turn: PageTurn.none,
            textDirection: direction,
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('a small table is on one page', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final height in [380.0, 430.0, 480.0, 560.0]) {
        tester.view.physicalSize = Size(360, height);
        await pump(tester, _look(size: 16));
        for (var page = 0; page < 40; page++) {
          if (find.bySemanticsLabel(RegExp('Wind, Sails, Sacks')).evaluate().isNotEmpty) break;
          controller.turn(1);
          await tester.pumpAndSettle();
        }
        expect(find.bySemanticsLabel(RegExp(r'Wind, Sails, Sacks[^]*Gale, Bare frames, 9\.5')), findsOneWidget,
            reason: 'a screen $height high');
      }
      // The page's own short wait, after a turn.
      await tester.pump(const Duration(seconds: 1));
      semantics.dispose();
    });

    testWidgets('all of it is there, in order, whatever the size', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final (screen, look, direction) in [
        (const Size(393, 851), _look(), TextDirection.ltr),
        (const Size(320, 420), _look(size: 26, indent: true, margin: 8), TextDirection.ltr),
        (const Size(740, 600), _look(size: 15, justify: true), TextDirection.ltr),
        (const Size(280, 700), _look(size: 32), TextDirection.rtl),
      ]) {
        tester.view.physicalSize = screen;
        await pump(tester, look, direction: direction);
        final said = StringBuffer();
        // A page of a table alone has no sentence of its own.
        for (var page = 0, still = 0; page < 80 && still < 3; page++) {
          // Too much for its page, it would say so.
          expect(tester.takeException(), isNull, reason: '$screen, page $page');
          for (final s in tester.widgetList<Semantics>(find.descendant(of: find.byType(PagedBook), matching: find.byType(Semantics)))) {
            if (s.properties.label case final label? when label != 'Bookmarked') said.write('$label ');
          }
          final at = controller.range!;
          controller.turn(1);
          await tester.pumpAndSettle();
          still = controller.range == at ? still + 1 : 0;
        }
        // (English set from the right has its lines' ends the other way round.)
        if (direction == TextDirection.rtl) continue;
        final all = said.toString().replaceAll(RegExp(r'\s+'), ' ');
        var from = 0;
        for (final start in [
          'Definition',
          'Key points',
          'A mill stops',
          '1. looked at',
          'bare frames',
          '4. listened',
          'When they whisper',
          'I have run',
          'Wind, Sails, Sacks',
          'Gale, Bare frames, 9.5',
          'A gale fills',
        ]) {
          final found = all.indexOf(start, from);
          expect(found, greaterThanOrEqualTo(0), reason: '"$start" on $screen, after ${all.substring(0, from).length} letters');
          from = found;
        }
      }
      await tester.pump(const Duration(seconds: 1));
      semantics.dispose();
    });
  });

  testWidgets('on the scroll a list stands in from the text, and a table has its rows', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('tv_set_apart');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async => switch (call.method) {
          'launchArgs' => <String, Object?>{},
          'listEngines' || 'listVoices' => const <Object?>[],
          'outputDir' => tmp.path,
          _ => null,
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
      tmp.deleteSync(recursive: true);
    });
    ListeningPrefs.reset();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 6000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: ReaderScreen(layout: layout, initialCursor: ReadingCursor.zero)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    Rect at(String start) => tester.getRect(find.byWidgetPredicate(
        (w) => w is BlockText && (w.item.block?.text.startsWith(start) ?? false)));
    final plain = at('Old millers');
    // A mark is on the line it is for.
    final words = tester.widget<SetApart>(find.byType(SetApart).first);
    final drawn = tester.widget<CustomPaint>(
        find.descendant(of: find.byWidget(words), matching: find.byType(CustomPaint)).first);
    expect((drawn.painter! as ApartPainter).style.leadingDistribution,
        DefaultTextStyle.of(tester.element(find.byWidget(words))).style.leadingDistribution);
    expect(at('looked at the sky').left, greaterThan(plain.left + 10));
    expect(at('full cloth for').left, greaterThan(at('looked at the sky').left + 10));
    expect(at('When they whisper').left, greaterThan(plain.left + 5));
    expect(at('The sails face').right, lessThan(plain.right + 0.5));
    expect(find.byType(TableView), findsOneWidget);
    expect(tester.getRect(find.byType(TableView)).height, greaterThan(80));
    // Nothing lies over what comes after it.
    var foot = 0.0;
    for (final e in find.byType(BlockText).evaluate()) {
      final r = tester.getRect(find.byWidget(e.widget));
      expect(r.top, greaterThanOrEqualTo(foot - 0.5));
      foot = r.bottom;
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
