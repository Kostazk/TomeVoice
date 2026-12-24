import 'package:flutter/material.dart';

import 'theme.dart';

/// [child], a list, over which [row] is hidden until the list is pulled down
/// a little at its top. It goes again when the list is scrolled on, unless
/// it is to be kept ([keep]).
class PulledDown extends StatefulWidget {
  const PulledDown({super.key, required this.row, required this.child, this.keep = false});

  final Widget row;
  final Widget child;
  final bool keep;

  @override
  State<PulledDown> createState() => _PulledDownState();
}

class _PulledDownState extends State<PulledDown> {
  /// How far the finger pulls past the list's end before the row shows, or
  /// is put away from a list with nowhere to scroll.
  static const _enough = 22.0;

  /// How far down the list the row is no longer wanted.
  static const _scrolledOn = 72.0;

  late var _shown = widget.keep;
  var _pulled = 0.0;

  @override
  void didUpdateWidget(PulledDown old) {
    super.didUpdateWidget(old);
    // Kept, it was in sight: no longer kept, it stays until it is put away.
    if (old.keep) _shown = true;
  }

  void _show(bool on) {
    if (on != _shown) setState(() => _shown = on);
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    switch (n) {
      case ScrollStartNotification():
        _pulled = 0;
      case OverscrollNotification(:final overscroll, dragDetails: _?):
        // The list stays put at its top (Android's own way).
        _pulled += overscroll;
      case ScrollUpdateNotification(dragDetails: _?) when n.metrics.pixels < n.metrics.minScrollExtent:
        // Or it follows the finger, and springs back.
        _pulled = n.metrics.pixels - n.metrics.minScrollExtent;
      case _:
    }
    if (_pulled <= -_enough) {
      _pulled = 0;
      _show(true);
    } else if (_pulled >= _enough || n.metrics.pixels > n.metrics.minScrollExtent + _scrolledOn) {
      _show(false);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // A screen reader has no pulling down: the row is always there for it.
    final shown = _shown || widget.keep || MediaQuery.accessibleNavigationOf(context);
    return Column(
      children: [
        ClipRect(
          child: AnimatedAlign(
            alignment: Alignment.bottomCenter,
            heightFactor: shown ? 1 : 0,
            duration: Motion.of(context, Motion.quick),
            curve: Motion.out,
            child: Visibility(
              visible: shown,
              maintainState: true,
              maintainAnimation: true,
              maintainSize: true,
              child: widget.row,
            ),
          ),
        ),
        Expanded(child: NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child)),
      ],
    );
  }
}
