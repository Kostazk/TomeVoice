import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'theme.dart';
import 'ui.dart';

/// A heading of an article, and the unit it is read from.
typedef ArticleHeading = ({String text, int unit});

/// The headings of the article in [layout], in order: its own, and the
/// names written for its parts when it has none. What it is called itself
/// ([titles], and its book's title) is none.
List<ArticleHeading> articleHeadings(ReadingLayout layout, {Iterable<String> titles = const []}) {
  if (layout.isEmpty) return const [];
  String plain(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
  final own = {for (final t in [layout.book.metadata.title, ...titles]) plain(t).toLowerCase()};
  final out = <ArticleHeading>[];
  void add(String said, int unit) {
    final text = plain(said);
    if (text.isEmpty || own.contains(text.toLowerCase())) return;
    // A chapter's name, and the heading it was taken from.
    if (out.isNotEmpty && out.last.unit == unit) return;
    out.add((text: text, unit: unit));
  }

  var chapter = -1;
  for (final item in layout.items) {
    if (item.chapter != chapter) {
      chapter = item.chapter;
      final section = layout.chapters[chapter];
      final named = layout.toc.where((t) => t.sectionIndex == section).firstOrNull?.title;
      if (layout.chapters.length > 1) {
        add(named ?? layout.book.sections[section].displayTitle, layout.chapterFirstUnit[chapter]);
      }
    }
    if (item.block?.role == BlockRole.heading && item.unitCount > 0) add(item.block!.text, item.firstUnit);
  }
  return out;
}

/// On an article's page, between its summary and its journal: its headings,
/// each a tap away from being read there.
class ArticleHeadingsSection extends StatefulWidget {
  const ArticleHeadingsSection({super.key, required this.headings, required this.onPick});
  final List<ArticleHeading> headings;

  /// Opens the article at a unit.
  final ValueChanged<int> onPick;

  @override
  State<ArticleHeadingsSection> createState() => _ArticleHeadingsSectionState();
}

class _ArticleHeadingsSectionState extends State<ArticleHeadingsSection> {
  /// Enough to see how an article goes, without pushing the journal far down.
  static const _few = 8;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final headings = widget.headings;
    // Not a button for the sake of one more.
    final cut = !_all && headings.length > _few + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('In this article'),
        const SizedBox(height: Gap.xs),
        for (final h in cut ? headings.take(_few) : headings)
          InkWell(
            borderRadius: BorderRadius.circular(Radii.row),
            onTap: () => widget.onPick(h.unit),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Gap.xs),
                  child: Text(
                    h.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context)).copyWith(height: 1.3),
                  ),
                ),
              ),
            ),
          ),
        if (cut)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _all = true),
              child: Text('Show all ${headings.length}'),
            ),
          ),
      ],
    );
  }
}
