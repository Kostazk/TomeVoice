// An article with no picture shows its site's icon on its tile: clear of the
// words at the foot and of the badge, however long its title is.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/book_card.dart';
import 'package:tomevoice_spike/library_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an article’s length fits the corner of its tile', () {
    expect(tileTime(40), '1 min');
    expect(tileTime(3300), '20 min');
    expect(tileTime(3300, speed: 2), '10 min');
    expect(tileTime(165 * 60), '1h');
    expect(tileTime(165 * 75), '1h 15m');
    expect(tileTime(0), '');
  });

  LibraryEntry article(String title) => LibraryEntry(
        id: 'a',
        title: title,
        authors: const ['Ted Chiang'],
        source: SourceKind.html,
        wordCount: 3000,
        sourcePath: '/a/book.html',
        addedAt: DateTime(2026, 12, 23),
        progress: 0.15,
        site: 'The New Yorker',
        siteIcon: '/a/site_icon.png',
      );

  for (final width in [110.0, 132.0, 170.0]) {
    for (final title in ['Short', 'ChatGPT Is a Blurry JPEG of the Web', 'A very long title for an article ' * 4]) {
      testWidgets('the icon is clear of the words: $width wide, ${title.length} letters', (tester) async {
        await tester.pumpWidget(MaterialApp(
          home: Center(
            child: SizedBox(
              width: width,
              height: width * 1.5,
              child: BookTile(entry: article(title), onOpen: () {}, onLongPress: () {}, articleView: true),
            ),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byType(SiteIcon), findsOneWidget);
        final icon = tester.getRect(find.byType(SiteIcon));
        // Its length stands across from the badge: 3,000 words, 15% heard.
        expect(find.textContaining('min'), findsOneWidget);
        // With no room left at all, there is no icon to be in the way.
        if (icon.isEmpty) return;
        expect(icon.overlaps(tester.getRect(find.text('The New Yorker'))), isFalse);
        expect(icon.overlaps(tester.getRect(find.text(title))), isFalse);
        expect(icon.overlaps(tester.getRect(find.text('15%'))), isFalse);
        expect(icon.overlaps(tester.getRect(find.textContaining('min'))), isFalse);
        final tile = tester.getRect(find.byType(BookTile));
        expect(tile.contains(icon.topLeft) && tile.contains(icon.bottomRight), isTrue);
      });
    }
  }
}
