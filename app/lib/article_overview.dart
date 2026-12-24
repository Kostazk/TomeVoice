import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'article_headings.dart';
import 'overview_shape.dart';
import 'theme.dart';

/// What an [ArticleOverview] shows and moves: it says when the text moves,
/// and the part of it on the screen.
abstract class OverviewTarget implements Listenable {
  /// The top and the foot of the screen in the whole text, 0 to 1.
  (double top, double foot) get window;

  /// Whether the last move was the reader's own.
  bool get byHand;

  /// The top of the screen to [top] of the whole.
  void jumpTo(double top);
}

/// The inks an [ArticleOverview] is drawn in: the page's own.
typedef OverviewInks = ({Color paper, Color ink, Color accent});

/// A long article seen whole, at the edge of its page: its paragraphs as
/// fine lines, its headings in the accent, its pictures as they lie, what
/// has been read darker, and a frame around the part on the screen. It
/// comes while the page is scrolled by hand and goes by itself; held, it
/// carries the page along. Scrolled far in one go, as one does looking for
/// a place, the names of its headings slide out beside it, each a tap away.
///
/// A screen reader has it as a slider, as the fast scroller is.
class ArticleOverview extends StatefulWidget {
  const ArticleOverview({
    super.key,
    required this.shape,
    required this.target,
    required this.child,
    required this.place,
    required this.inks,
    this.headings = const [],
    this.headingAt = const [],
    required this.onHeading,
    this.top = 0,
    this.bottom = 0,
    this.onDrag,
  }) : assert(headings.length == headingAt.length);

  final OverviewShape shape;
  final OverviewTarget target;
  final Widget child;

  /// How far has been read, 0 to 1.
  final ValueListenable<double> place;
  final OverviewInks inks;

  /// The article's headings, and where each is in the whole.
  final List<ArticleHeading> headings;
  final List<double> headingAt;
  final ValueChanged<ArticleHeading> onHeading;

  /// Room kept clear of it: the bars over the page.
  final double top;
  final double bottom;

  /// It is taken hold of (true) and let go (false).
  final void Function(bool dragging)? onDrag;

  /// Fewer headings than this are seen well enough on the strip.
  static const fewestNames = 3;

  @override
  State<ArticleOverview> createState() => _ArticleOverviewState();
}

class _ArticleOverviewState extends State<ArticleOverview> {
  static const _step = 0.05;
  static const _padding = 8.0;
  static const _row = 44.0;

  bool _shown = false;

  /// It has been shown once: until then its names are not built.
  bool _met = false;
  bool _names = false;
  bool _dragging = false;
  Timer? _hide;

  /// The top of the screen as this move by hand began.
  double _from = 0;

  /// The part on the screen, for the frame; and the heading it is under.
  final _window = ValueNotifier<(double, double)>((0, 0));
  final _under = ValueNotifier<int>(-1);
  final _list = ScrollController();

  /// As it was taken hold of: how far under the frame's top the finger is,
  /// and how much of the text the screen shows.
  double _grip = 0;

  @override
  void initState() {
    super.initState();
    widget.target.addListener(_onMove);
  }

  @override
  void didUpdateWidget(ArticleOverview old) {
    super.didUpdateWidget(old);
    if (identical(old.target, widget.target)) return;
    old.target.removeListener(_onMove);
    widget.target.addListener(_onMove);
  }

  @override
  void dispose() {
    widget.target.removeListener(_onMove);
    _hide?.cancel();
    _window.dispose();
    _under.dispose();
    _list.dispose();
    super.dispose();
  }

  bool get _hasNames => widget.headings.length >= ArticleOverview.fewestNames;

  void _onMove() {
    if (!mounted) return;
    if (!_dragging && !widget.target.byHand) {
      // The voice has the page again.
      if (_shown && _hide == null) _away();
      return;
    }
    final now = widget.target.window;
    _window.value = now;
    _under.value = _headingUnder(now);
    if (!_shown) {
      _from = now.$1;
      setState(() => _shown = _met = true);
    } else if (!_names && _hasNames && (now.$1 - _from).abs() > 1.5 * (now.$2 - now.$1)) {
      _showNames();
    }
    if (!_dragging) _awayLater();
  }

  /// The heading of what is at the top of the screen, or just under it.
  int _headingUnder((double, double) w) =>
      widget.headingAt.lastIndexWhere((at) => at <= w.$1 + (w.$2 - w.$1) * 0.3);

  void _showNames() {
    setState(() => _names = true);
    _follow(jump: true);
  }

  /// The names' list, where there are more than fit, kept at the one the
  /// page is under.
  void _follow({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_list.hasClients) return;
      final p = _list.position;
      final to = ((_under.value + 0.5) * _row - p.viewportDimension / 2).clamp(0.0, p.maxScrollExtent);
      if (jump || (p.pixels - to).abs() > _row) _list.jumpTo(to);
    });
  }

  void _awayLater() {
    _hide?.cancel();
    // The names stay long enough to be read and tapped.
    _hide = Timer(Duration(milliseconds: _names ? 2600 : 1400), _away);
  }

  void _away() {
    _hide?.cancel();
    _hide = null;
    if (!mounted || _dragging) return;
    setState(() {
      _shown = false;
      _names = false;
    });
  }

  void _take(double y, double track) {
    final (top, foot) = widget.target.window;
    final f = y / track;
    // Held on the frame, it is carried; elsewhere, it comes there.
    _grip = f >= top && f <= foot ? f - top : (foot - top) / 2;
    _hide?.cancel();
    HapticFeedback.selectionClick();
    widget.onDrag?.call(true);
    setState(() {
      _dragging = true;
      _shown = _met = true;
      _names = _hasNames;
    });
    if (_names) _follow(jump: true);
    _carry(y, track);
  }

  void _carry(double y, double track) {
    final (top, foot) = widget.target.window;
    final tall = foot - top;
    final to = (y / track - _grip).clamp(0.0, math.max(0.0, 1 - tall)).toDouble();
    widget.target.jumpTo(to);
    final now = (to, math.min(1.0, to + tall));
    _window.value = now;
    final under = _headingUnder(now);
    if (under == _under.value) return;
    // A tick as it comes under another heading, so a drag is felt.
    _under.value = under;
    unawaited(HapticFeedback.selectionClick());
    if (_names) _follow();
  }

  void _letGo() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    _awayLater();
    widget.onDrag?.call(false);
  }

  void _pick(int i) {
    HapticFeedback.selectionClick();
    _away();
    widget.onHeading(widget.headings[i]);
  }

  /// A screen reader's swipe up or down.
  void _nudge(int direction) {
    final (top, foot) = widget.target.window;
    widget.onDrag?.call(true);
    widget.target.jumpTo((top + direction * _step).clamp(0.0, math.max(0.0, 1 - (foot - top))).toDouble());
    widget.onDrag?.call(false);
  }

  String _valueAt(double f) {
    final through = '${(f.clamp(0.0, 1.0) * 100).round()}%';
    final h = widget.headingAt.lastIndexWhere((at) => at <= f + 0.001);
    return h < 0 ? through : '${widget.headings[h].text}, $through';
  }

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          widget.child,
          Positioned(
            top: widget.top,
            bottom: widget.bottom,
            left: 0,
            right: 0,
            child: LayoutBuilder(builder: _overview),
          ),
        ],
      );

  Widget _overview(BuildContext context, BoxConstraints box) {
    final d = Motion.of(context, Motion.standard);
    // Slimmer where it lies over the words.
    final wide = box.maxWidth >= 600;
    final width = wide ? 68.0 : 44.0;
    final track = math.max(1.0, box.maxHeight - 2 * _padding);
    final inks = widget.inks;
    final edge = BorderSide(color: inks.ink.withValues(alpha: 0.14));
    final names = math.min(wide ? 300.0 : 240.0, box.maxWidth - width - 72);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (_met && _hasNames && names >= 120)
          Positioned(
            right: width,
            top: 0,
            bottom: 0,
            width: names,
            child: ClipRect(
              child: IgnorePointer(
                ignoring: !_names,
                child: ExcludeSemantics(
                  excluding: !_names,
                  child: AnimatedSlide(
                    offset: _names ? Offset.zero : const Offset(1, 0),
                    duration: d,
                    curve: Motion.out,
                    child: AnimatedOpacity(
                      opacity: _names ? 1 : 0,
                      duration: d,
                      curve: Motion.out,
                      child: Align(alignment: Alignment.centerRight, child: _contents(context, edge)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: width,
          child: IgnorePointer(
            ignoring: !_shown,
            child: AnimatedOpacity(
              opacity: _shown ? 1 : 0,
              duration: d,
              curve: Motion.out,
              child: AnimatedSlide(
                offset: _shown ? Offset.zero : const Offset(0.25, 0),
                duration: d,
                curve: Motion.out,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTapUp: (g) {
                    _take(g.localPosition.dy - _padding, track);
                    _letGo();
                  },
                  onVerticalDragStart: (g) => _take(g.localPosition.dy - _padding, track),
                  onVerticalDragUpdate: (g) => _carry(g.localPosition.dy - _padding, track),
                  onVerticalDragEnd: (_) => _letGo(),
                  onVerticalDragCancel: _letGo,
                  child: DecoratedBox(
                    key: const ValueKey('overview'),
                    decoration: BoxDecoration(
                      color: inks.paper.withValues(alpha: 0.94),
                      border: Border(left: edge),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(9, _padding, 7, _padding),
                      child: ValueListenableBuilder<double>(
                        valueListenable: widget.place,
                        builder: (context, place, frame) => RepaintBoundary(
                          child: CustomPaint(
                            painter: _ShapePainter(widget.shape, widget.headingAt, place, inks),
                            child: frame,
                          ),
                        ),
                        child: RepaintBoundary(child: CustomPaint(painter: _WindowPainter(_window, inks, _dragging))),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // As a screen reader has it, there whether it is shown or not.
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: 48,
          child: ValueListenableBuilder<(double, double)>(
            valueListenable: _window,
            builder: (context, w, _) => Semantics(
              container: true,
              slider: true,
              label: 'Overview',
              value: _valueAt(w.$1),
              increasedValue: _valueAt(w.$1 + _step),
              decreasedValue: _valueAt(w.$1 - _step),
              onIncrease: () => _nudge(1),
              onDecrease: () => _nudge(-1),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ],
    );
  }

  /// The headings' names, the one the page is under marked.
  Widget _contents(BuildContext context, BorderSide edge) {
    final inks = widget.inks;
    const corner = Radius.circular(Radii.row);
    return NotificationListener<ScrollNotification>(
      // Looked through by hand, it waits.
      onNotification: (n) {
        if (n is ScrollUpdateNotification && n.dragDetails != null) _awayLater();
        return true;
      },
      child: Material(
        color: inks.paper.withValues(alpha: 0.97),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.only(topLeft: corner, bottomLeft: corner),
          side: edge,
        ),
        clipBehavior: Clip.antiAlias,
        child: ValueListenableBuilder<int>(
          valueListenable: _under,
          builder: (context, under, _) => ListView.builder(
            controller: _list,
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: Gap.xs),
            itemExtent: _row,
            itemCount: widget.headings.length,
            itemBuilder: (context, i) {
              final here = i == under;
              return Semantics(
                button: true,
                selected: here,
                child: InkWell(
                  onTap: () => _pick(i),
                  child: Row(
                    children: [
                      AnimatedContainer(
                        duration: Motion.of(context, Motion.quick),
                        width: 2.5,
                        height: 18,
                        margin: const EdgeInsets.only(left: 10, right: 10),
                        color: here ? inks.accent : inks.accent.withValues(alpha: 0),
                      ),
                      Expanded(
                        child: Text(
                          widget.headings[i].text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Skin.ui(
                            size: 14,
                            weight: here ? FontWeight.w700 : FontWeight.w500,
                            color: here ? inks.ink : inks.ink.withValues(alpha: 0.72),
                          ),
                        ),
                      ),
                      const SizedBox(width: Gap.m),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The text from far off: a fine line for every few of its own.
class _ShapePainter extends CustomPainter {
  const _ShapePainter(this.shape, this.headings, this.place, this.inks);

  final OverviewShape shape;
  final List<double> headings;
  final double place;
  final OverviewInks inks;

  static const _pitch = 3.25;

  @override
  void paint(Canvas canvas, Size size) {
    final rows = (size.height / _pitch).floor();
    if (rows <= 0) return;
    final pitch = size.height / rows;
    final line = Paint()..strokeWidth = 1.1;
    final solid = Paint();
    // The lines beside a heading make way for it.
    final clear = {
      for (final at in headings)
        for (var r = (at * rows).round() - 1; r <= (at * rows).round() + 1; r++) r,
    };
    final lines = shape.lines(rows);
    for (var r = 0; r < lines.length; r++) {
      final (:mark, :from, :to) = lines[r];
      final y = (r + 0.5) * pitch;
      // What has been read is darker than what is to come.
      final read = y / size.height <= place;
      final strong = read ? 0.62 : 0.27;
      switch (mark) {
        case OverviewMark.picture:
          solid.color = inks.ink.withValues(alpha: read ? 0.34 : 0.17);
          // Row on row, one block.
          canvas.drawRect(Rect.fromLTRB(0, y - pitch / 2, size.width, y + pitch / 2 + 0.3), solid);
        case OverviewMark.heading || OverviewMark.text || OverviewMark.quote || OverviewMark.small:
          if (clear.contains(r)) continue;
          line.color = inks.ink.withValues(alpha: mark == OverviewMark.small ? strong * 0.6 : strong);
          canvas.drawLine(Offset(from * size.width, y), Offset(to * size.width, y), line);
      }
    }
    solid.color = inks.accent;
    for (final at in headings) {
      final y = (at * rows).round().clamp(0, rows - 1) * pitch + pitch / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, y - 1.25, size.width * 0.62, 2.5), const Radius.circular(1.25)),
        solid,
      );
    }
    // The place itself: a small lozenge in the margin.
    if (place > 0 && place < 1) {
      final y = place * size.height;
      canvas.drawPath(
        Path()
          ..moveTo(-7, y)
          ..lineTo(-4, y - 3)
          ..lineTo(-1, y)
          ..lineTo(-4, y + 3)
          ..close(),
        solid,
      );
    }
  }

  @override
  bool shouldRepaint(_ShapePainter old) =>
      !identical(old.shape, shape) || !identical(old.headings, headings) || old.place != place || old.inks != inks;
}

/// The frame around what is on the screen.
class _WindowPainter extends CustomPainter {
  _WindowPainter(this.window, this.inks, this.held) : super(repaint: window);

  final ValueListenable<(double, double)> window;
  final OverviewInks inks;
  final bool held;

  @override
  void paint(Canvas canvas, Size size) {
    final (top, foot) = window.value;
    if (foot <= top) return;
    // Never too slight to be seen, nor off the end.
    final tall = math.max(14.0, (foot - top) * size.height);
    final y = (top * size.height).clamp(0.0, math.max(0.0, size.height - tall)).toDouble();
    final frame = RRect.fromRectAndRadius(Rect.fromLTWH(-4, y, size.width + 8, tall), const Radius.circular(4));
    canvas.drawRRect(frame, Paint()..color = inks.accent.withValues(alpha: held ? 0.2 : 0.12));
    canvas.drawRRect(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = inks.accent.withValues(alpha: held ? 0.95 : 0.7),
    );
  }

  @override
  bool shouldRepaint(_WindowPainter old) => !identical(old.window, window) || old.inks != inks || old.held != held;
}
