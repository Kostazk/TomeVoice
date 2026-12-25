import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'paged_view.dart';

// What a writer set apart from the run of the text, in one plain way whatever
// the page it came from looked like: a list's points and numbers in a margin
// of their own, a line beside a quotation, a thin frame round a box, a table's
// rows and columns. Measured and drawn here for the scroll
// (reader_screen.dart) and the pages (paged_view.dart) both.

/// How item [i] of a layout is set apart: the room round its words, and what
/// is drawn there. Null for one that is not ([apartOf]).
@immutable
class Apart {
  const Apart({
    required this.start,
    required this.end,
    required this.over,
    required this.top,
    required this.bottom,
    required this.gap,
    this.mark,
    this.markGap = 0,
    this.boxed = false,
    this.opens = false,
    this.closes = false,
    this.quoteAt,
    this.quoteOn = false,
    this.title = false,
  });

  /// Room beside the words: where they start, and where they end.
  final double start, end;

  /// Clear space above, outside the box this opens; and inside its top edge.
  final double over, top;

  /// Space inside the foot of the box this closes, and after the item: within
  /// the box, when that goes on.
  final double bottom, gap;

  /// What its list puts before it, and how far from its words.
  final String? mark;
  final double markGap;

  /// Whether it is in a box, and is the first and the last there.
  final bool boxed, opens, closes;

  /// Where the line beside a quotation is, and whether the next item is in
  /// the same quotation.
  final double? quoteAt;
  final bool quoteOn;

  /// Whether it is what a box is called.
  final bool title;

  /// Whether what is drawn beside it goes on through the gap after it.
  bool get runsOn => boxed && !closes || quoteOn;

  /// The room its words are set in, of [width].
  double inside(double width) => math.max(40, width - start - end);
}

/// What is told of an item from those round it, for a whole layout at once.
class _Place {
  _Place(this.look, this.quoted);
  final BlockLook look;
  final bool quoted;
  bool boxOn = false, boxFrom = false, quoteOn = false, quoteFrom = false, listOn = false, listFrom = false;

  /// The longest mark at each depth of the list it is in.
  List<int> marks = const [];
}

/// Whether [b] is someone else's words, set beside a line.
bool isQuoted(Block b) => b.look.quoted || b.role == BlockRole.quote;

final _places = Expando<List<_Place?>>();

List<_Place?> _placesIn(ReadingLayout l) => _places[l] ??= () {
      final out = List<_Place?>.generate(l.items.length, (i) {
        final b = l.items[i].block;
        if (b == null) return null;
        final quoted = isQuoted(b);
        return b.look.isPlain && !quoted ? null : _Place(b.look, quoted);
      }, growable: false);
      List<int>? run;
      for (var i = 0; i < out.length; i++) {
        final here = out[i];
        if (here == null) {
          run = null;
          continue;
        }
        final before = i > 0 && l.items[i - 1].chapter == l.items[i].chapter ? out[i - 1] : null;
        if (before != null) {
          final box = here.look.box > 0 && before.look.box == here.look.box;
          final same = box || here.look.box == before.look.box;
          here.boxFrom = before.boxOn = box;
          here.quoteFrom = before.quoteOn = same && here.quoted && before.quoted;
          here.listFrom = before.listOn = same && here.look.depth > 0 && before.look.depth > 0 && here.quoted == before.quoted;
        }
        if (here.look.depth == 0) {
          run = null;
          continue;
        }
        if (!here.listFrom || run == null) run = [];
        final deep = here.look.depth;
        while (run.length < deep) {
          run.add(0);
        }
        run[deep - 1] = math.max(run[deep - 1], here.look.mark?.length ?? 0);
        here.marks = run;
      }
      return out;
    }();

/// How item [i] of [l] is set apart on a column [width] wide; null when it is
/// a plain paragraph, heading or picture.
Apart? apartOf(ReadingLayout l, int i, PageLook look, double width) {
  final p = _placesIn(l)[i];
  if (p == null) return null;
  final em = look.textScaler.scale(look.text.fontSize ?? 19);
  final block = l.items[i].block!;
  final grid = block.role == BlockRole.grid;
  final plain = paragraphGap(look);
  final boxed = p.look.box > 0;
  final pad = boxed ? math.min(14.0, width * 0.05) : 0.0;
  final quote = p.quoted ? em * 0.75 : 0.0;
  var list = 0.0;
  for (var d = 0; d < p.look.depth && d < p.marks.length; d++) {
    list += em * math.max(1.25, p.marks[d] * 0.55 + 0.45);
  }
  list = math.min(list, width * 0.4);

  final opens = boxed && !p.boxFrom, closes = boxed && !p.boxOn;
  final before = i > 0 && l.items[i - 1].chapter == l.items[i].chapter ? l.items[i - 1] : null;
  final begins = opens || grid || p.quoted && !p.quoteFrom || p.look.depth > 0 && !p.listFrom;
  final ends = closes || p.quoted && !p.quoteOn || p.look.depth > 0 && !p.listOn;
  final head = l.items[i].isTitle || block.role == BlockRole.heading;

  // Between paragraphs that are only indented there is no space, and what is
  // set apart needs some.
  var over = 0.0;
  if (begins && before != null) {
    final had = before.block == null || before.block!.role == BlockRole.heading
        ? 18.0
        : _placesIn(l)[i - 1] == null
            ? plain
            : math.max(plain, em * 0.6);
    over = math.max(0, (opens ? em * 0.95 : em * 0.6) - had);
  }
  final next = i + 1 < l.items.length && l.items[i + 1].chapter == l.items[i].chapter ? l.items[i + 1].block : null;
  final gap = p.look.boxTitle
      ? em * 0.35
      : closes
          ? math.max(plain, em * 0.95)
          : grid
              ? (next?.role == BlockRole.caption ? em * 0.4 : math.max(plain, em * 0.8))
              : p.listOn
                  ? math.max(em * 0.25, plain * 0.55)
                  : head
                      ? 18.0
                      : ends
                          ? math.max(plain, em * 0.6)
                          : plain;
  return Apart(
    start: pad + quote + list,
    end: pad,
    over: over,
    top: opens ? 11 : 0,
    bottom: closes ? 12 : 0,
    gap: gap,
    mark: p.look.mark,
    markGap: em * 0.45,
    boxed: boxed,
    opens: opens,
    closes: closes,
    quoteAt: p.quoted ? pad : null,
    quoteOn: p.quoteOn,
    title: p.look.boxTitle,
  );
}

/// What a box is called, in it: small, in the page's soft ink.
TextStyle boxTitleStyle(PageLook look) => noteStyle(look).copyWith(fontWeight: FontWeight.w600, height: 1.35);

/// [child], the words of an item set as [apart] says, on the scroll.
class SetApart extends StatelessWidget {
  const SetApart({super.key, required this.apart, required this.look, required this.style, required this.child});

  final Apart apart;
  final PageLook look;

  /// The words' own, which the mark before them has too.
  final TextStyle style;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final a = apart;
    return Padding(
      padding: EdgeInsets.only(bottom: a.runsOn ? 0 : a.gap),
      child: CustomPaint(
        painter: ApartPainter(
          apart: a,
          look: look,
          // With what the words have round them (how a line's height is shared
          // above and below it), so that the mark is on their line.
          style: DefaultTextStyle.of(context).style.merge(style),
          rtl: Directionality.of(context) == TextDirection.rtl,
          over: a.over,
          top: a.top,
          bottom: a.bottom,
          gap: a.runsOn ? a.gap : 0,
        ),
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(a.start, a.over + a.top, a.end, a.bottom + (a.runsOn ? a.gap : 0)),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Draws what is beside and round an item, or the part of it on a page: its
/// mark, the line of a quotation, the frame of a box, open where the box goes
/// on in the next item or on the next page.
class ApartPainter extends CustomPainter {
  ApartPainter({
    required this.apart,
    required this.look,
    required this.style,
    required this.rtl,
    required this.over,
    required this.top,
    required this.bottom,
    required this.gap,
    this.first = true,
    this.last = true,
  });

  final Apart apart;
  final PageLook look;
  final TextStyle style;
  final bool rtl;

  /// The space round the words here, as in [Apart]: what a page's top or foot
  /// cuts off is 0.
  final double over, top, bottom, gap;

  /// Whether the item's first line is here, and its last.
  final bool first, last;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = look.text.color ?? const Color(0xFF808080);
    final a = apart;
    if (a.boxed) {
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = ink.withValues(alpha: 0.26);
      const r = Radius.circular(4);
      final left = 0.5, right = size.width - 0.5;
      final opens = a.opens && first, closes = a.closes && last;
      final from = opens ? over + 0.5 : 0.0;
      final to = closes ? size.height - 0.5 : size.height;
      if (opens && closes) {
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(left, from, right, to), r), line);
      } else {
        final path = Path();
        if (opens) {
          path
            ..moveTo(left, to)
            ..lineTo(left, from + r.y)
            ..arcToPoint(Offset(left + r.x, from), radius: r)
            ..lineTo(right - r.x, from)
            ..arcToPoint(Offset(right, from + r.y), radius: r)
            ..lineTo(right, to);
        } else if (closes) {
          path
            ..moveTo(left, from)
            ..lineTo(left, to - r.y)
            ..arcToPoint(Offset(left + r.x, to), radius: r, clockwise: false)
            ..lineTo(right - r.x, to)
            ..arcToPoint(Offset(right, to - r.y), radius: r, clockwise: false)
            ..lineTo(right, from);
        } else {
          path
            ..moveTo(left, from)
            ..lineTo(left, to)
            ..moveTo(right, from)
            ..lineTo(right, to);
        }
        canvas.drawPath(path, line);
      }
    }
    if (a.quoteAt case final at?) {
      final from = over + top;
      final to = a.quoteOn && last ? size.height : size.height - bottom - gap;
      final x = rtl ? size.width - at - 2 : at;
      canvas.drawRect(Rect.fromLTRB(x, from, x + 2, to), Paint()..color = ink.withValues(alpha: 0.32));
    }
    final mark = a.mark;
    if (mark != null && first) {
      final words = TextPainter(
        text: TextSpan(text: mark, style: style.copyWith(color: (style.color ?? ink).withValues(alpha: 0.75))),
        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
        textScaler: look.textScaler,
      )..layout();
      final x = math.max(0.0, a.start - a.markGap - words.width);
      words
        ..paint(canvas, Offset(rtl ? size.width - x - words.width : x, over + top))
        ..dispose();
    }
  }

  @override
  bool shouldRepaint(ApartPainter old) =>
      old.apart != apart ||
      old.look != look ||
      old.style != style ||
      old.rtl != rtl ||
      old.over != over ||
      old.gap != gap ||
      old.first != first ||
      old.last != last;
}

/// A table laid out on a column: each cell's words wrapped in the width its
/// column gets, the type a little smaller where that lets it fit.
class LaidTable {
  LaidTable(BlockLook table, PageLook look, this.width, {required this.rtl})
      : heads = table.heads,
        ink = look.text.color ?? const Color(0xFF808080) {
    final rows = table.cells;
    final columns = rows.isEmpty ? 0 : rows.first.length;
    numbers = [for (var c = 0; c < columns; c++) _ofNumbers(rows.skip(heads).map((r) => r[c]))];
    final room = math.max(40.0, width - _beside * 2 * math.max(0, columns - 1));
    final plain = noteStyle(look).copyWith(color: look.text.color, height: 1.35);

    var least = const <double>[], most = const <double>[];
    double all(List<double> of) => of.fold(0, (a, b) => a + b);
    for (final scale in const [1.0, 0.93, 0.86, 0.8]) {
      _clear();
      final body = plain.copyWith(fontSize: (plain.fontSize ?? 15) * scale);
      final head = body.copyWith(fontWeight: FontWeight.w600, color: noteStyle(look).color);
      cells = [
        for (final (r, row) in rows.indexed)
          [
            for (final (c, words) in row.indexed)
              TextPainter(
                text: TextSpan(
                  text: words,
                  style: (r < heads ? head : body)
                      .copyWith(fontFeatures: numbers[c] ? const [FontFeature.tabularFigures()] : null),
                ),
                textAlign: numbers[c] ? TextAlign.end : TextAlign.start,
                textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                textScaler: look.textScaler,
              )..layout(),
          ],
      ];
      least = [for (var c = 0; c < columns; c++) cells.fold(8.0, (w, row) => math.max(w, row[c].minIntrinsicWidth + 1))];
      most = [for (var c = 0; c < columns; c++) cells.fold(8.0, (w, row) => math.max(w, row[c].maxIntrinsicWidth + 1))];
      if (all(least) <= room) break;
    }
    final needs = all(least), wants = all(most);
    if (needs > room) {
      // Not even its longest words fit: they are broken.
      widths = [for (final w in least) w * room / needs];
    } else if (wants <= room) {
      widths = [for (final w in most) w + (room - wants) * w / wants];
    } else {
      widths = [
        for (var c = 0; c < columns; c++) least[c] + (most[c] - least[c]) * (room - needs) / math.max(1, wants - needs),
      ];
    }
    tops = [0];
    for (final (r, row) in cells.indexed) {
      var tall = 0.0;
      for (final (c, cell) in row.indexed) {
        cell.layout(minWidth: widths[c], maxWidth: widths[c]);
        tall = math.max(tall, cell.height);
      }
      tops.add(tops.last + tall + _above * (r == 0 ? 1 : 2));
    }
  }

  static const _beside = 7.0, _above = 6.0;

  final double width;
  final bool rtl;
  final int heads;
  final Color ink;
  List<List<TextPainter>> cells = const [];

  /// Which columns are numbers, set to end under one another.
  late final List<bool> numbers;
  late final List<double> widths;

  /// Top of each row, then the bottom of the last.
  late final List<double> tops;

  double get height => tops.last;

  /// Draw rows [from] to [to], the first at the top.
  void paint(Canvas canvas, int from, int to) {
    final line = Paint()..color = ink.withValues(alpha: 0.16);
    final under = Paint()..color = ink.withValues(alpha: 0.4);
    for (var r = from; r < to && r < cells.length; r++) {
      final y = tops[r] - tops[from];
      if (r > from) canvas.drawRect(Rect.fromLTWH(0, y - 0.5, width, 1), r == heads ? under : line);
      var x = 0.0;
      for (final (c, cell) in cells[r].indexed) {
        cell.paint(canvas, Offset(rtl ? width - x - widths[c] : x, y + (r == 0 ? 0 : _above)));
        x += widths[c] + _beside * 2;
      }
    }
  }

  void _clear() {
    for (final row in cells) {
      for (final cell in row) {
        cell.dispose();
      }
    }
    cells = const [];
  }

  void dispose() => _clear();

  static final _number = RegExp(r'^[^\p{L}\d]{0,3}\d[\d.,:\s–-]*[^\d\s]{0,3}$', unicode: true);

  static bool _ofNumbers(Iterable<String> cells) {
    final said = [for (final c in cells) if (c.isNotEmpty && !RegExp(r'^[-–—]+$').hasMatch(c)) c];
    return said.isNotEmpty && said.every((c) => c.length <= 16 && _number.hasMatch(c));
  }
}

/// Rows [from] to [to] of a table.
class TablePainter extends CustomPainter {
  const TablePainter(this.table, this.from, this.to);
  final LaidTable table;
  final int from, to;

  @override
  void paint(Canvas canvas, Size size) => table.paint(canvas, from, to);

  @override
  bool shouldRepaint(TablePainter old) => old.table != table || old.from != from || old.to != to;
}

/// What a screen reader says of rows [from] to [to] of [table].
String tableSaid(BlockLook table, int from, int to) =>
    [for (final r in table.cells.sublist(from, to)) r.where((c) => c.isNotEmpty).join(', ')].join('. ');

/// A table on the scroll.
class TableView extends StatefulWidget {
  const TableView({super.key, required this.block, required this.look});
  final Block block;
  final PageLook look;

  @override
  State<TableView> createState() => _TableViewState();
}

class _TableViewState extends State<TableView> {
  LaidTable? _laid;
  Object? _for;

  @override
  void dispose() {
    _laid?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, room) {
          final rtl = Directionality.of(context) == TextDirection.rtl;
          final now = (widget.block, widget.look.key, widget.look.status.color, room.maxWidth, rtl);
          if (now != _for) {
            _laid?.dispose();
            _laid = LaidTable(widget.block.look, widget.look, room.maxWidth, rtl: rtl);
            _for = now;
          }
          final laid = _laid!;
          return Semantics(
            label: tableSaid(widget.block.look, 0, laid.cells.length),
            child: CustomPaint(
              size: Size(laid.width, laid.height),
              painter: TablePainter(laid, 0, laid.cells.length),
            ),
          );
        },
      );
}
