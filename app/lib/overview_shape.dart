import 'dart:math' as math;

import 'package:tomevoice_document/tomevoice_document.dart';

/// What a part of a text looks like from far off.
enum OverviewMark { text, heading, quote, small, picture }

/// A line of the overview: what it is of, and how much of the measure it
/// takes, from [from] to [to] (0 to 1).
typedef OverviewLine = ({OverviewMark mark, double from, double to});

/// The shape of a whole text, seen from far off: how much of its length
/// each of its items takes, told from their words (what is off the screen
/// has no height yet).
class OverviewShape {
  OverviewShape._(this.marks, this._starts, this._lasts);

  factory OverviewShape.of(ReadingLayout layout) {
    final marks = <OverviewMark>[];
    final starts = <double>[0];
    final lasts = <double>[];
    var y = 0.0;
    for (final item in layout.items) {
      final block = item.block;
      final mark = switch (block?.role) {
        null || BlockRole.heading => OverviewMark.heading,
        BlockRole.figure => OverviewMark.picture,
        BlockRole.quote => OverviewMark.quote,
        BlockRole.caption || BlockRole.footnote || BlockRole.table || BlockRole.grid || BlockRole.code => OverviewMark.small,
        _ => OverviewMark.text,
      };
      final letters = (block?.text ?? item.title ?? '').length;
      final measure = switch (mark) {
        OverviewMark.heading => 28,
        OverviewMark.small => 56,
        OverviewMark.quote => 40,
        _ => 44,
      };
      final lines = math.max(1, (letters / measure).ceil());
      y += switch (mark) {
        OverviewMark.heading => 1.5 * lines + 1.5,
        // A picture as wide as the page, at its own shape.
        OverviewMark.picture => 1 + 13 * _tall(block!),
        OverviewMark.small => 0.8 * lines + 0.8,
        _ => lines + 0.8,
      };
      marks.add(mark);
      starts.add(y);
      lasts.add(letters == 0 ? 1 : letters / measure - (lines - 1));
    }
    if (y > 0) {
      for (var i = 0; i < starts.length; i++) {
        starts[i] /= y;
      }
    }
    return OverviewShape._(marks, starts, lasts);
  }

  static double _tall(Block b) {
    final w = b.imageWidth ?? 0, h = b.imageHeight ?? 0;
    return w <= 0 || h <= 0 ? 0.6 : (h / w).clamp(0.15, 1.4);
  }

  /// What each item is.
  final List<OverviewMark> marks;

  /// Where each item starts, 0 to 1, and the end of the last.
  final List<double> _starts;

  /// How full each item's last line is.
  final List<double> _lasts;

  int get length => marks.length;
  double start(int item) => _starts[item];
  double end(int item) => _starts[item + 1];

  /// Where [within] (0 to 1) of [item] is in the whole.
  double at(int item, [double within = 0]) =>
      length == 0 ? 0 : start(item) + (end(item) - start(item)) * within.clamp(0.0, 1.0);

  /// The item at [f] of the whole, and how far down it.
  ({int item, double within}) find(double f) {
    if (length == 0) return (item: 0, within: 0);
    var low = 0, high = length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (start(mid) <= f) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    final tall = end(low) - start(low);
    return (item: low, within: tall <= 0 ? 0 : ((f - start(low)) / tall).clamp(0.0, 1.0));
  }

  /// The whole drawn in [rows] lines. Each stands for many of the text's:
  /// a paragraph's last is as short as its own is, and one too short to
  /// have a line of its own goes with what is beside it.
  List<OverviewLine> lines(int rows) {
    if (length == 0 || rows <= 0) return const [];
    final out = <OverviewLine>[];
    for (var r = 0; r < rows; r++) {
      final (:item, within: _) = find((r + 0.5) / rows);
      final mark = marks[item];
      final last = r + 1 == rows || find((r + 1.5) / rows).item != item;
      final from = mark == OverviewMark.quote ? 0.14 : 0.0;
      final full = mark == OverviewMark.quote ? 0.94 : 1.0;
      out.add((
        mark: mark,
        from: from,
        to: last && mark != OverviewMark.picture ? from + (full - from) * _lasts[item].clamp(0.22, 1.0) : full,
      ));
    }
    return out;
  }
}
