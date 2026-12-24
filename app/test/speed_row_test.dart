// The speed control: a speed between the common ones (1.35 after + and −)
// shows in the row of speeds as a segment of its own, lit, in its place;
// on a phone's width the six still fit without scrolling.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/listen_sheet.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/theme.dart';

void main() {
  // The interface's own face, so widths are a phone's, not the test font's
  // (every letter a square).
  setUpAll(() async {
    final loader = FontLoader(Skin.uiFamily)..addFont(rootBundle.load('assets/fonts/Figtree-Variable.ttf'));
    await loader.load();
  });
  tearDown(ListeningPrefs.reset);

  Future<ListeningPrefs> pumpSpeed(WidgetTester tester, double speed, {String? language, String? bookId, bool article = false}) async {
    // A small phone: 360 dp wide, the sheet's own margins inside it.
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final prefs = ListeningPrefs.memory..setSpeed(speed);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
          child: StatefulBuilder(
            builder: (context, setState) => SpeedControl(
              prefs: prefs,
              language: language,
              bookId: bookId,
              article: article,
              onChanged: ({required bool restart}) => setState(() {}),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return prefs;
  }

  Finder inRow(String text) => find.descendant(of: find.byKey(const Key('speed-row')), matching: find.text(text));

  testWidgets('a speed between the common ones is shown and lit in the row', (tester) async {
    final prefs = await pumpSpeed(tester, 1.0);
    expect(inRow('1×'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('speed-row')), matching: find.byType(SingleChildScrollView)),
        findsNothing);

    // + seven times: 1.35.
    for (var i = 0; i < 7; i++) {
      await tester.tap(find.byTooltip('Faster'));
      await tester.pumpAndSettle();
    }
    expect(prefs.speedFor(null), closeTo(1.35, 0.0001));
    expect(find.text('1.35×'), findsOneWidget, reason: 'the value above the row');
    expect(inRow('1.35'), findsOneWidget, reason: 'and its own segment in the row');
    final labels = [
      for (final t in tester.widgetList<Text>(find.descendant(
          of: find.byKey(const Key('speed-row')), matching: find.byType(Text))))
        t.data,
    ];
    expect(labels, ['0.75', '1', '1.25', '1.35', '1.5', '2'], reason: 'in its place among the others');
    expect(tester.takeException(), isNull, reason: 'no overflow at 360 dp');
    expect(find.descendant(of: find.byKey(const Key('speed-row')), matching: find.byType(SingleChildScrollView)),
        findsNothing,
        reason: 'six fit without scrolling');
    expect(
      find.ancestor(of: inRow('1.35'), matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.selected == true)),
      findsOneWidget,
      reason: 'lit',
    );

    // A common speed picked: the extra segment goes.
    await tester.tap(inRow('1.5'));
    await tester.pumpAndSettle();
    expect(prefs.speedFor(null), 1.5);
    expect(inRow('1.35'), findsNothing);
    expect(inRow('1.5×'), findsOneWidget);
  });

  testWidgets('a book is read carefully or quickly, each at its own speed', (tester) async {
    final prefs = await pumpSpeed(tester, 1.5, language: 'en', bookId: 'essay');
    expect(find.text('Careful 1.5×'), findsOneWidget);
    await tester.tap(find.text('Quick 1.95×'));
    await tester.pumpAndSettle();
    expect(prefs.speedFor('essay', language: 'en'), 1.95);
    expect(find.textContaining('For this book only'), findsNothing, reason: 'the quick speed is every quick one’s');
    await tester.tap(find.byTooltip('Faster'));
    await tester.pumpAndSettle();
    expect(find.text('Quick 2×'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Careful 1.5×'));
    await tester.pumpAndSettle();
    expect(prefs.speedFor('essay', language: 'en'), 1.5);
    expect(prefs.quickSpeed(language: 'en'), 2.0);
  });

  testWidgets('an article is called one', (tester) async {
    final prefs = await pumpSpeed(tester, 1.0, language: 'en', bookId: 'essay', article: true);
    expect(find.text('For this book only'), findsNothing);
    await tester.tap(find.text('For this article only'));
    await tester.pumpAndSettle();
    expect(prefs.speedByBook, contains('essay'));
  });

  testWidgets('a book speed adjustment is shared by its language and can be overridden', (tester) async {
    final prefs = await pumpSpeed(tester, 1.0, language: 'el', bookId: 'greek');
    await tester.tap(inRow('1.25×'));
    await tester.pumpAndSettle();
    expect(prefs.speedFor('another Greek book', language: 'el'), 1.25);
    expect(prefs.speedFor('English book', language: 'en'), 1.0);
    await tester.tap(find.textContaining('For this book only'));
    await tester.pumpAndSettle();
    await tester.tap(inRow('1.5×'));
    await tester.pumpAndSettle();
    expect(prefs.speedFor('greek', language: 'el'), 1.5);
    expect(prefs.speedFor('another Greek book', language: 'el'), 1.25);
    await tester.tap(find.textContaining('For this book only'));
    await tester.pumpAndSettle();
    expect(prefs.speedFor('greek', language: 'el'), 1.25);
    expect(tester.takeException(), isNull);
  });

}
