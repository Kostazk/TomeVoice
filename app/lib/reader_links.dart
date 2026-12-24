import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:tomevoice_document/tomevoice_document.dart';

import 'book_actions.dart' show openOriginal;
import 'found_via.dart';
import 'prefs.dart';
import 'shared_text.dart' show copiedLinkAt, saveLink, savesLinks;
import 'theme.dart';
import 'ui.dart';

// The links in an article's words: drawn with a thin line under them, and
// opened by a tap, on the scroll (reader_text.dart) and on the pages
// (paged_view.dart). Everywhere else a tap still brings the bars.

/// The thin line under words that are a link, in [ink]'s own colour.
Color linkLine(Color? ink) => (ink ?? const Color(0xFF808080)).withValues(alpha: 0.5);

/// The link of [links] under a finger at [local], in a paragraph whose words
/// from one offset to another lie in the boxes [boxesOf] gives; null when
/// there is none.
TextLink? linkUnder(List<TextLink> links, Offset local, List<TextBox> Function(int start, int end) boxesOf) {
  for (final l in links) {
    if (l.end <= l.start) continue;
    for (final b in boxesOf(l.start, l.end)) {
      if (b.toRect().inflate(5).contains(local)) return l;
    }
  }
  return null;
}

/// [child], text with links in it: a tap on one goes to [onLink]. A finger
/// anywhere else is not this one's, so the page has the tap.
class LinkTaps extends StatelessWidget {
  const LinkTaps({super.key, required this.linkAt, required this.onLink, required this.child});

  /// The link at a place on the screen, which is at [local] in [child].
  final TextLink? Function(Offset local, Offset global) linkAt;
  final ValueChanged<TextLink> onLink;
  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          _LinkTap: GestureRecognizerFactoryWithHandlers<_LinkTap>(_LinkTap.new, (tap) {
            tap
              ..linkAt = linkAt
              ..onTapUp = (d) {
                final link = linkAt(d.localPosition, d.globalPosition);
                if (link != null) onLink(link);
              };
          }),
        },
        child: child,
      );
}

class _LinkTap extends TapGestureRecognizer {
  TextLink? Function(Offset local, Offset global)? linkAt;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      linkAt?.call(event.localPosition, event.position) != null && super.isPointerAllowed(event);
}

/// Words that are shown and never read, a caption's, with their links.
class LinkedText extends StatefulWidget {
  const LinkedText({super.key, required this.text, required this.links, required this.style, required this.onLink});

  final String text;
  final List<TextLink> links;
  final TextStyle style;
  final ValueChanged<TextLink> onLink;

  @override
  State<LinkedText> createState() => _LinkedTextState();
}

class _LinkedTextState extends State<LinkedText> {
  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) {
    if (widget.links.isEmpty) return Text(widget.text, style: widget.style);
    return LinkTaps(
      linkAt: (_, global) {
        final p = paragraphOf(_key.currentContext?.findRenderObject());
        return p == null
            ? null
            : linkUnder(widget.links, p.globalToLocal(global),
                (s, e) => p.getBoxesForSelection(TextSelection(baseOffset: s, extentOffset: e)));
      },
      onLink: widget.onLink,
      child: Text.rich(
        TextSpan(children: [
          for (final (s, e, linked) in cutAtLinks(widget.links, 0, widget.text.length))
            TextSpan(text: widget.text.substring(s, e), style: linked ? linkStyle(widget.style.color) : null),
        ]),
        key: _key,
        style: widget.style,
      ),
    );
  }
}

final _shown = Expando<String>();
final _noteNumber = RegExp(r'^[0-9]{1,4}$');

/// [block]'s text as it is set on the page, letter for letter as long as it
/// is: the number of a note, which no voice says, is raised ("union.¹").
String shownText(Block block) => _shown[block] ??= () {
      StringBuffer? out;
      var at = 0;
      for (final s in block.sentences) {
        for (final r in s.silent) {
          if (r.start < at || r.end > block.text.length || r.end <= r.start) continue;
          final mark = block.text.substring(r.start, r.end);
          if (!_noteNumber.hasMatch(mark)) continue;
          (out ??= StringBuffer())
            ..write(block.text.substring(at, r.start))
            ..write([for (final d in mark.codeUnits) superscriptNumber(d - 0x30)].join());
          at = r.end;
        }
      }
      return out == null ? block.text : '$out${block.text.substring(at)}';
    }();

/// The laid-out paragraph in [r]: text may wrap its own in semantics or
/// selection render objects.
RenderParagraph? paragraphOf(RenderObject? r) {
  if (r == null || r is RenderParagraph) return r as RenderParagraph?;
  RenderParagraph? found;
  r.visitChildren((child) => found ??= paragraphOf(child));
  return found;
}

/// The line under a link's words, in a paragraph of [ink].
TextStyle linkStyle(Color? ink) => TextStyle(
      decoration: TextDecoration.underline,
      decorationColor: linkLine(ink),
      decorationThickness: 1,
    );

/// [start] to [end] of a paragraph, cut where its [links] begin and end.
Iterable<(int start, int end, bool linked)> cutAtLinks(List<TextLink> links, int start, int end) sync* {
  var at = start;
  for (final l in links) {
    if (l.end <= at || l.start >= end) continue;
    final s = l.start < at ? at : l.start;
    final e = l.end > end ? end : l.end;
    if (s > at) yield (at, s, false);
    if (e > s) yield (s, e, true);
    at = e;
  }
  if (at < end) yield (at, end, false);
}

/// What a tapped link offers: its page in the browser, or saved to read, as
/// found by way of [via], what it was in.
Future<void> showLinkSheet(BuildContext context, String href, {String words = '', FoundVia? via}) async {
  final to = Uri.tryParse(href);
  final site = (to?.host ?? '').replaceFirst(RegExp(r'^www\.'), '');
  final path = to == null || to.path.length < 2 ? '' : Uri.decodeFull(_decodable(to.path));
  final picked = await showModalBottomSheet<String>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(words.isEmpty ? site : words),
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.s),
            child: Text('$site$path', maxLines: 2, overflow: TextOverflow.ellipsis, style: Skin.label(ctx, size: 13.5)),
          ),
          SheetAction(
            icon: Icons.open_in_new_rounded,
            label: 'Open',
            detail: 'In your browser, or its own app',
            onTap: () => Navigator.pop(ctx, 'open'),
          ),
          if (savesLinks)
            SheetAction(
              icon: Icons.bookmark_add_outlined,
              label: 'Save to read here',
              detail: 'As an article; this one stays open',
              onTap: () => Navigator.pop(ctx, 'save'),
            ),
          SheetAction(
            icon: Icons.copy_rounded,
            label: 'Copy the link',
            onTap: () => Navigator.pop(ctx, 'copy'),
          ),
          const SizedBox(height: Gap.s),
        ],
      ),
    ),
  );
  if (!context.mounted) return;
  switch (picked) {
    case 'open':
      await openOriginal(context, href);
    case 'save':
      saveLink(href, via: via);
    case 'copy':
      await Clipboard.setData(ClipboardData(text: href));
      // Not offered back in the library.
      final at = await copiedLinkAt();
      final prefs = ListeningPrefs.loaded;
      if (at != null && prefs != null) {
        prefs
          ..copiedLinkSeen = at
          ..save();
      }
      if (context.mounted) showSnack(context, 'Copied.');
  }
}

/// [path] when its escapes can be undone, else with none that can fail.
String _decodable(String path) {
  try {
    Uri.decodeFull(path);
    return path;
  } on Object {
    return path.replaceAll('%', '%25');
  }
}
