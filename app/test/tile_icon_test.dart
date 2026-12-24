// An article with no picture shows its site's icon on its tile: clear of the
// words at the foot and of the badge, however long its title is. No word of
// a title is cut in two for want of room.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/book_card.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/organise.dart';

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

  test('the list says how long an article takes, as its tile does, to its last words', () {
    LibraryEntry at(double progress, {int words = 3300}) => LibraryEntry(
          id: 'a',
          title: 'Rice',
          authors: const [],
          source: SourceKind.html,
          wordCount: words,
          sourcePath: '/a/book.html',
          addedAt: DateTime.now(),
          progress: progress,
        );
    expect(articleLine(at(0)), '20 min · added today');
    expect(articleLine(at(0), speed: 2), startsWith('10 min'));
    expect(articleLine(at(0.5)), '50% · 10 min left');
    final nearly = at(0.994, words: 60);
    expect((nearly.finished, wordsLeft(nearly)), (false, 1), reason: 'not over yet');
    expect(articleLine(nearly), endsWith('1 min left'));
  });

  test('the place in an article is no more than its own name when it has one part', () {
    const long = 'Cowardly, cynical and a bully on the cheap, he is always overdetermined by it';
    LibraryEntry at(String title, String? where, {String? own}) => LibraryEntry(
          id: 'a',
          title: title,
          ownTitle: own,
          authors: const [],
          source: SourceKind.html,
          wordCount: 300,
          sourcePath: '/a/book.html',
          addedAt: DateTime.now(),
          openedAt: DateTime.now(),
          progress: 0.85,
          where: where,
        );
    expect(placeIn(at('Rice', 'Rice')), isNull);
    expect(placeIn(at('Rice', null)), isNull);
    // A long name is cut short where the place is kept.
    expect(placeIn(at(long, 'Cowardly, cynical and a bully on the cheap, he is always…')), isNull);
    // Called something else since, by its reader or by the model.
    expect(placeIn(at('On power', 'COWARDLY, cynical and a bully on the cheap, he is always…', own: long)), isNull);
    expect(progressLine(at('On power', 'Rice', own: 'Rice')), '85% · read today');
    // A chapter is still named, one that begins as the book does too.
    expect(progressLine(at('Rice', 'The mill')), '85% · The mill');
    expect(placeIn(at('Rice and salt', 'Rice')), 'Rice');
    expect(placeIn(at('On power', 'Part one…', own: long)), 'Part one…');
  });

  test('a count says what was counted', () {
    LibraryEntry one(String id, {String? site}) => LibraryEntry(
          id: id,
          title: id,
          authors: const [],
          source: SourceKind.html,
          wordCount: 10,
          sourcePath: '/$id',
          addedAt: DateTime(2026, 12, 23),
          site: site,
        );
    bool article(LibraryEntry e) => e.site != null;
    final book = one('a'), page = one('b', site: 'Site'), other = one('c', site: 'Site');
    expect(countOf([book], article), '1 book');
    expect(countOf([page, other], article), '2 articles');
    expect(countOf([book, page, other], article), '3 items');
    expect(countOf(const [], article), '0 books');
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

  testWidgets('a long word makes its title smaller, and is not cut', (tester) async {
    Future<TextStyle> style(String title, {double width = 120}) async {
      await tester.pumpWidget(MaterialApp(
        home: Center(
          child: SizedBox(
            width: width,
            height: width * 1.6,
            child: BookTile(entry: article(title), onOpen: () {}, onLongPress: () {}, articleView: true),
          ),
        ),
      ));
      return tester.widget<Text>(find.text(title)).style!;
    }

    final plain = await style('On the web');
    // The test font is as wide as it is high: 8 letters of 13 are wider than
    // the 99 a tile of 120 leaves.
    final long = await style('Exchange on the web');
    expect(long.fontSize, lessThan(plain.fontSize!));
    expect(long.fontSize! * 8, lessThanOrEqualTo(99));
    // One that would have to be tiny is cut after all.
    final longest = await style('Internationalisation');
    expect(longest.fontSize, closeTo(plain.fontSize! * 0.72, 0.01));
  });

  testWidgets('a cover drawn from the title says its site, and no file type', (tester) async {
    Future<void> show(LibraryEntry entry) =>
        tester.pumpWidget(MaterialApp(home: Center(child: BookCover(entry: entry, width: 112))));
    await show(article('On the web'));
    expect(find.text('The New Yorker'), findsOneWidget);
    await show(LibraryEntry(
      id: 'b',
      title: 'Pasted words',
      authors: const [],
      source: SourceKind.text,
      wordCount: 300,
      sourcePath: '/b/book.txt',
      addedAt: DateTime(2026, 12, 23),
    ));
    expect(find.text('Pasted words'), findsOneWidget);
    expect(find.text('TXT'), findsNothing);
  });
}
