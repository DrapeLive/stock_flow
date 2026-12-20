import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

enum LoadingSkeletonLayout {
  list,
  cards,
  detail,
  ledger,
  stock,
  grid,
  dashboard,
  settings,
  image,
}

/// A placeholder for content that has no usable result yet.
///
/// The reveal timer only delays the placeholder. Its caller remains free to
/// replace it with content, an empty state, or an error on any frame.
class LoadingSkeleton extends StatefulWidget {
  const LoadingSkeleton({
    super.key,
    this.layout = LoadingSkeletonLayout.list,
    this.inline = false,
    this.count,
    this.label = 'Loading',
    this.padding,
  });

  final LoadingSkeletonLayout layout;
  final bool inline;
  final int? count;
  final String label;
  final EdgeInsets? padding;

  @override
  State<LoadingSkeleton> createState() => _LoadingSkeletonState();
}

class _LoadingSkeletonState extends State<LoadingSkeleton>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  AnimationController? _pulse;
  late final Timer _reveal;
  bool _visible = false;
  bool _motionEnabled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reveal = Timer(const Duration(milliseconds: 120), () {
      setState(() => _visible = true);
      _updatePulse();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerEnabled = TickerMode.of(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    _motionEnabled = widget.layout != LoadingSkeletonLayout.image &&
        tickerEnabled &&
        !reducedMotion &&
        routeVisible;
    _updatePulse();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _updatePulse();

  void _updatePulse() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (_visible &&
        _motionEnabled &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed)) {
      final pulse = _pulse ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 950),
      );
      if (!pulse.isAnimating) pulse.repeat(reverse: true);
    } else if (_pulse case final pulse? when pulse.isAnimating) {
      pulse.reset();
    }
  }

  @override
  void dispose() {
    _reveal.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _pulse?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final count = (widget.count ?? (widget.inline ? 2 : 5)).clamp(1, 12);
    final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final color = Theme.of(context).colorScheme.onSurface;
    final padding = widget.padding ??
        (layout == LoadingSkeletonLayout.image
            ? EdgeInsets.zero
            : widget.inline
                ? const EdgeInsets.symmetric(vertical: 8)
                : const EdgeInsets.all(16));
    return Semantics(
      label: widget.label,
      child: IgnorePointer(
        child: Padding(
          padding: padding,
          child: LayoutBuilder(builder: (context, constraints) {
            final width =
                constraints.hasBoundedWidth ? constraints.maxWidth : 240.0;
            final columns = switch (layout) {
              LoadingSkeletonLayout.grid ||
              LoadingSkeletonLayout.dashboard =>
                width >= 520 ? 3 : 2,
              _ => 1,
            };
            final rowHeight = switch (layout) {
              LoadingSkeletonLayout.list => 66.0,
              LoadingSkeletonLayout.cards => 132.0,
              LoadingSkeletonLayout.detail => 108.0,
              LoadingSkeletonLayout.ledger => 55.0,
              LoadingSkeletonLayout.stock => 86.0,
              LoadingSkeletonLayout.grid => (width / columns) + 44,
              LoadingSkeletonLayout.dashboard => 106.0,
              LoadingSkeletonLayout.settings => 102.0,
              LoadingSkeletonLayout.image => width,
            };
            final height = layout == LoadingSkeletonLayout.image &&
                    constraints.hasBoundedHeight
                ? constraints.maxHeight
                : math.min(
                    constraints.maxHeight,
                    (count / columns).ceil() *
                        rowHeight *
                        textScale.clamp(1.0, 1.6),
                  );
            return Align(
              alignment: Alignment.topCenter,
              heightFactor: widget.inline ? 1 : null,
              child: SizedBox(
                width: width,
                height: height,
                child: _visible
                    ? RepaintBoundary(
                        child: CustomPaint(
                          painter: _SkeletonPainter(
                            pulse: _pulse ?? const AlwaysStoppedAnimation(0.0),
                            color: color,
                            layout: layout,
                            count: count,
                            columns: columns,
                            rowHeight: rowHeight * textScale.clamp(1.0, 1.6),
                          ),
                        ),
                      )
                    : null,
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _SkeletonPainter extends CustomPainter {
  _SkeletonPainter({
    required this.pulse,
    required this.color,
    required this.layout,
    required this.count,
    required this.columns,
    required this.rowHeight,
  }) : super(repaint: pulse);

  final Animation<double> pulse;
  final Color color;
  final LoadingSkeletonLayout layout;
  final int count;
  final int columns;
  final double rowHeight;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final phase = Curves.easeInOut.transform(pulse.value);
    final block = Paint()..color = color.withValues(alpha: .08 + .035 * phase);
    final card = Paint()..color = color.withValues(alpha: .035);

    void shape(double x, double y, double w, double h,
        {double radius = 5, bool background = false}) {
      if (w <= 0 || h <= 0 || y >= size.height) return;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, w, math.min(h, size.height - y)),
          Radius.circular(radius),
        ),
        background ? card : block,
      );
    }

    if (layout == LoadingSkeletonLayout.image) {
      shape(0, 0, size.width, size.height, radius: 8);
      return;
    }

    const gap = 12.0;
    final width = (size.width - gap * (columns - 1)) / columns;
    for (var index = 0; index < count; index++) {
      final x = (index % columns) * (width + gap);
      final y = (index ~/ columns) * rowHeight;
      if (y >= size.height) break;
      switch (layout) {
        case LoadingSkeletonLayout.list:
          shape(x, y + 11, 34, 34, radius: 17);
          shape(x + 46, y + 12, (width - 46) * .60, 13);
          shape(x + 46, y + 33, (width - 46) * .42, 10);
        case LoadingSkeletonLayout.ledger:
          shape(x, y + 10, width * .52, 12);
          shape(x, y + 28, width * .31, 9);
          shape(x + width * .77, y + 12, width * .23, 12);
        case LoadingSkeletonLayout.stock:
          shape(x, y + 5, 58, 58, radius: 10);
          shape(x + 70, y + 13, (width - 70) * .61, 14);
          shape(x + 70, y + 39, (width - 70) * .38, 11);
        case LoadingSkeletonLayout.cards:
        case LoadingSkeletonLayout.detail:
        case LoadingSkeletonLayout.settings:
          shape(x, y, width, rowHeight - gap, radius: 12, background: true);
          shape(x + 14, y + 15, width * .50, 14);
          shape(x + 14, y + 40, width * .70, 10);
          shape(x + 14, y + 61, width * .36, 10);
          if (layout == LoadingSkeletonLayout.cards) {
            shape(x + 14, y + 89, width * .24, 15);
            shape(x + width * .69, y + 89, width * .24, 15);
          }
        case LoadingSkeletonLayout.grid:
          shape(x, y, width, rowHeight - gap, radius: 12, background: true);
          shape(x, y, width, rowHeight - 58, radius: 10);
          shape(x + 10, y + rowHeight - 49, width * .67, 12);
          shape(x + 10, y + rowHeight - 29, width * .40, 9);
        case LoadingSkeletonLayout.dashboard:
          shape(x, y, width, rowHeight - gap, radius: 12, background: true);
          shape(x + 12, y + 17, width * .57, 11);
          shape(x + 12, y + 46, width * .37, 24);
        case LoadingSkeletonLayout.image:
          break;
      }
    }
  }

  @override
  bool shouldRepaint(_SkeletonPainter oldDelegate) =>
      oldDelegate.pulse != pulse ||
      oldDelegate.color != color ||
      oldDelegate.layout != layout ||
      oldDelegate.count != count ||
      oldDelegate.columns != columns ||
      oldDelegate.rowHeight != rowHeight;
}
