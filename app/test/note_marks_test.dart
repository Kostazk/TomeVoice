// The number of a note is raised where it is set, on the scroll and in
// pages; the book's own text, which places and quotes are counted in, keeps
// it as it was, letter for letter.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/reader_links.dart';
import 'package:tomevoice_spike/reader_text.dart';
import 'package:tomevoice_spike/scheduler.dart';

const _page = '<html><body><p>The union.<sup>15</sup> She writes in 2026, see chapter 2.</p>'
    '<div role="doc-footnote"><sup>15</sup> Annie Levin, 2026.</div><p>It was so.<sup>[3]</sup> He went home.</p></body></html>';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a note’s number is raised, and no other', () {
    final blocks = blocksFromHtml(_page);
    expect([for (final b in blocks) shownText(b)],
        ['The union.¹⁵ She writes in 2026, see chapter 2.', '¹⁵ Annie Levin, 2026.', 'It was so.[3] He went home.']);
    for (final b in blocks) {
      expect(shownText(b).length, b.text.length);
      expect(identical(shownText(b), shownText(b)), isTrue, reason: 'worked out once');
    }
    expect(blocks.first.text, startsWith('The union.15 She'));
  });

  testWidgets('a paragraph is set with it, read or not', (tester) async {
    final layout = ReadingLayout.build(ingestString(_page, filename: 'a.html'));
    final item = layout.items.firstWhere((i) => i.block?.text.startsWith('The union') ?? false);
    final cursor = ValueNotifier<int>(-1);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: BlockText(
          item: item,
          layout: layout,
          cursor: cursor,
          word: ValueNotifier<WordMark>(WordMark.none),
          style: const TextStyle(fontSize: 14, color: Colors.black),
          wash: Colors.yellow,
          wordWash: Colors.orange,
          onTapUnit: (_) {},
          onLongPressUnit: (_, __) {},
        ),
      ),
    ));
    String set() => tester.widget<RichText>(find.byType(RichText)).text.toPlainText();
    expect(set(), 'The union.¹⁵ She writes in 2026, see chapter 2.');
    cursor.value = item.firstUnit;
    await tester.pump();
    expect(set(), 'The union.¹⁵ She writes in 2026, see chapter 2.');
  });
}
