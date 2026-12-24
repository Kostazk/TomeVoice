import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'theme.dart';
import 'ui.dart';

/// A heading of an article, and the unit it is read from.
typedef ArticleHeading = ({String text, int unit});

/// The headings of the article in [layout], in order: its own, and the
/// names written for its parts when it has none. What it is called itself
/// ([titles], its book's title, and the heading it opens with, which may be
/// an earlier name of it) is none.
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
    if (item.block?.role == BlockRole.heading && item.unitCount > 0 && item.firstUnit > layout.chapterFirstUnit.first) {
      add(item.block!.text, item.firstUnit);
    }
  }
  return out;
}

/// On an article's page, between its summary and its journal: its headings,
/// each a tap away from being read there.
class ArticleHeadingsSection extends StatefulWidget {
  const ArticleHeadingsSection({super.key, required this.headings, required this.onPick, this.at});
  final List<ArticleHeading> headings;

  /// Opens the article at a unit.
  final ValueChanged<int> onPick;

  /// The unit its reader is at: the part it is in is marked. Null for one
  /// not begun, or read to its end.
  final int? at;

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
    final at = widget.at;
    final current = at == null ? -1 : headings.lastIndexWhere((h) => h.unit <= at);
    // Not a button for the sake of one more, and never the part being read
    // left out.
    final cut = !_all && headings.length > _few + 1 && current < _few;
    final shown = cut ? headings.take(_few).toList() : headings;
    final line = Divider(height: 1, thickness: 1, indent: 50, color: Skin.outlineOn(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Contents'),
        const SizedBox(height: Gap.m),
        Material(
          color: Skin.capsuleOn(context),
          shape: Skin.cardShape(context, Radii.row + 4),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, h) in shown.indexed) ...[
                if (i > 0) line,
                _row(context, i + 1, h, current: i == current),
              ],
              if (cut) ...[
                line,
                InkWell(
                  onTap: () => setState(() => _all = true),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Center(
                      child: Text('Show all ${headings.length}',
                          style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, int number, ArticleHeading h, {required bool current}) {
    final accent = Skin.accentInkOf(context);
    return Semantics(
      button: true,
      selected: current,
      child: InkWell(
        onTap: () => widget.onPick(h.unit),
        child: Ink(
          color: current ? Skin.accentOf(context).withValues(alpha: 0.14) : null,
          padding: const EdgeInsets.fromLTRB(Gap.l, 13, Gap.m, 13),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Text('$number', style: Skin.meta(context, size: 11.5, color: current ? accent : null)),
              ),
              Expanded(
                child: Text(
                  h.text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Skin.ui(
                    size: 15,
                    weight: current ? FontWeight.w700 : FontWeight.w500,
                    color: current ? accent : Skin.inkOn(context),
                  ).copyWith(height: 1.3),
                ),
              ),
              const SizedBox(width: Gap.s),
              Icon(Icons.chevron_right_rounded, size: 22, color: current ? accent : Skin.inkFaintOn(context)),
            ],
          ),
        ),
      ),
    );
  }
}
