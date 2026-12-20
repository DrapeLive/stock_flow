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
  directory,
  orderDetail,
  invoiceSetup,
  salesRules,
  invoiceDetail,
  analytics,
  masters,
  financial,
}

extension on LoadingSkeletonLayout {
  int get initialCount => switch (this) {
        LoadingSkeletonLayout.salesRules => 2,
        LoadingSkeletonLayout.orderDetail ||
        LoadingSkeletonLayout.analytics ||
        LoadingSkeletonLayout.financial =>
          3,
        LoadingSkeletonLayout.invoiceDetail ||
        LoadingSkeletonLayout.invoiceSetup ||
        LoadingSkeletonLayout.masters =>
          4,
        LoadingSkeletonLayout.image => 1,
        _ => 5,
      };

  double heightAt(int index, double width) => switch (this) {
        LoadingSkeletonLayout.list => 58,
        LoadingSkeletonLayout.cards => 151,
        LoadingSkeletonLayout.detail => index == 0 ? 84 : 128,
        LoadingSkeletonLayout.ledger => 62,
        LoadingSkeletonLayout.stock => 78,
        LoadingSkeletonLayout.grid => width + 46,
        LoadingSkeletonLayout.dashboard => 106,
        LoadingSkeletonLayout.settings => 132,
        LoadingSkeletonLayout.image => width,
        LoadingSkeletonLayout.directory => 88,
        LoadingSkeletonLayout.orderDetail => const [
            52.0,
            158.0,
            116.0
          ][index % 3],
        LoadingSkeletonLayout.invoiceSetup ||
        LoadingSkeletonLayout.salesRules =>
          const [153.0, 174.0, 193.0, 72.0][index % 4],
        LoadingSkeletonLayout.invoiceDetail => const [
            84.0,
            68.0,
            176.0,
            126.0
          ][index % 4],
        LoadingSkeletonLayout.analytics => const [
            222.0,
            103.0,
            187.0
          ][index % 3],
        LoadingSkeletonLayout.masters => const [
            106.0,
            105.0,
            56.0,
            152.0
          ][index % 4],
        LoadingSkeletonLayout.financial => const [72.0, 70.0, 70.0][index % 3],
      };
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
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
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
    final count = (widget.count ?? (widget.inline ? 2 : layout.initialCount))
        .clamp(1, 12);
    final textScale =
        (MediaQuery.textScalerOf(context).scale(16) / 16).clamp(1.0, 1.6);
    final colors = Theme.of(context).colorScheme;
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
            final tileWidth = (width - (columns - 1) * 12) / columns;
            var contentHeight = 0.0;
            for (var index = 0; index < count; index += columns) {
              contentHeight += layout.heightAt(index, tileWidth) * textScale;
            }
            final height = layout == LoadingSkeletonLayout.image &&
                    constraints.hasBoundedHeight
                ? constraints.maxHeight
                : math.min(constraints.maxHeight, contentHeight);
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
                            colors: colors,
                            layout: layout,
                            count: count,
                            columns: columns,
                            textScale: textScale,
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
    required this.colors,
    required this.layout,
    required this.count,
    required this.columns,
    required this.textScale,
  }) : super(repaint: pulse);

  final Animation<double> pulse;
  final ColorScheme colors;
  final LoadingSkeletonLayout layout;
  final int count;
  final int columns;
  final double textScale;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final phase = Curves.easeInOut.transform(pulse.value);
    final block = Paint()
      ..color = colors.onSurface.withValues(alpha: .075 + .035 * phase);
    final card = Paint()..color = colors.surface;
    final border = Paint()
      ..color = colors.outlineVariant.withValues(alpha: .48)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    void shape(double x, double y, double w, double h,
        {double radius = 5, bool background = false}) {
      if (w <= 0 || h <= 0 || y >= size.height || x >= size.width) return;
      final bounds = RRect.fromRectAndRadius(
        Rect.fromLTWH(
            x, y, math.min(w, size.width - x), math.min(h, size.height - y)),
        Radius.circular(radius),
      );
      canvas.drawRRect(bounds, background ? card : block);
      if (background) canvas.drawRRect(bounds.deflate(.5), border);
    }

    if (layout == LoadingSkeletonLayout.image) {
      shape(0, 0, size.width, size.height, radius: 8);
      return;
    }

    const gap = 12.0;
    final width = (size.width - gap * (columns - 1)) / columns;
    var y = 0.0;
    for (var index = 0; index < count; index++) {
      final x = (index % columns) * (width + gap);
      if (y >= size.height) break;
      final rowHeight = layout.heightAt(index, width);
      void box(double left, double top, double wide, double tall,
          {double radius = 5, bool background = false}) {
        shape(x + left, y + top * textScale, wide, tall * textScale,
            radius: radius, background: background);
      }

      void panel({double radius = 12, double spacing = gap}) {
        box(0, 0, width, rowHeight - spacing, radius: radius, background: true);
      }

      void title({double top = 14}) => box(14, top, width * .43, 14);

      void field(double top) {
        box(14, top, width - 28, 43, radius: 9, background: true);
        box(25, top + 16, width * .49, 11);
        box(width - 35, top + 18, 9, 7, radius: 2);
      }

      void values(double top, int rows) {
        for (var row = 0; row < rows; row++) {
          final offset = top + row * 27;
          box(14, offset, width * .31, 9);
          box(width * .63, offset, width * .30, 10);
          if (row + 1 < rows) box(14, offset + 18, width - 28, 1);
        }
      }

      void chips(double top, int cells) {
        final cell = (width - 28 - (cells - 1) * 6) / cells;
        for (var i = 0; i < cells; i++) {
          box(14 + i * (cell + 6), top, cell, 26, radius: 8);
        }
      }

      switch (layout) {
        case LoadingSkeletonLayout.list:
          box(4, 12, 29, 29, radius: 14);
          box(42, 12, width * .48, 11);
          box(42, 31, width * .33, 9);
          box(4, 53, width - 8, 1);
        case LoadingSkeletonLayout.directory:
          panel(radius: 14, spacing: 10);
          box(14, 22, 36, 36, radius: 18);
          box(62, 14, width * .47, 12);
          box(62, 34, width * .36, 10);
          box(62, 52, width * .22, 13, radius: 6);
          box(width - 28, 31, 12, 12);
        case LoadingSkeletonLayout.ledger:
          panel(spacing: 5);
          box(12, 12, width * .47, 11);
          box(12, 31, width * .35, 10);
          box(width * .73, 12, width * .22, 11);
          box(width * .79, 31, width * .16, 9);
        case LoadingSkeletonLayout.stock:
          panel(radius: 10, spacing: 8);
          box(8, 9, 52, 52, radius: 8);
          box(70, 17, math.max(0, width - 178) * .75, 12);
          box(70, 40, math.max(0, width - 178) * .55, 9);
          box(width - 94, 19, 32, 32, radius: 16);
          box(width - 56, 19, 32, 32, radius: 16);
          box(width - 19, 30, 10, 8);
        case LoadingSkeletonLayout.cards:
          panel(radius: 18, spacing: 8);
          box(14, 15, 36, 36, radius: 18);
          box(60, 15, width * .40, 13);
          box(60, 36, width * .28, 11);
          box(width * .76, 14, width * .19, 23, radius: 12);
          box(width * .82, 43, width * .13, 9);
          box(14, 67, width * .40, 11);
          box(14, 93, width - 28, 1);
          box(14, 109, width * .29, 13);
          box(width * .72, 108, width * .23, 17);
        case LoadingSkeletonLayout.detail:
          panel();
          title();
          values(40, index == 0 ? 1 : 3);
        case LoadingSkeletonLayout.settings:
          panel();
          title();
          field(41);
          box(14, 98, width * .32, 10);
        case LoadingSkeletonLayout.grid:
          panel();
          box(0, 0, width, rowHeight - 57, radius: 10);
          box(10, rowHeight - 47, width * .67, 12);
          box(10, rowHeight - 29, width * .40, 9);
        case LoadingSkeletonLayout.dashboard:
          panel();
          box(12, 15, 27, 27, radius: 8);
          box(48, 17, width * .49, 11);
          box(12, 54, width * .37, 22);
        case LoadingSkeletonLayout.orderDetail:
          panel();
          switch (index % 3) {
            case 0:
              chips(7, 3);
            case 1:
              title();
              values(42, 4);
            case 2:
              title();
              box(14, 43, 45, 45, radius: 8);
              box(69, 48, width * .42, 12);
              box(69, 71, width * .31, 10);
              box(width * .80, 49, width * .15, 15);
          }
        case LoadingSkeletonLayout.invoiceSetup:
        case LoadingSkeletonLayout.salesRules:
          panel();
          box(14, 13, 19, 19, radius: 5);
          box(43, 16, width * .49, 13);
          switch (index % 4) {
            case 0:
              field(42);
              box(14, 103, width * .48, 12);
              box(14, 120, width * .55, 8);
              box(width - 52, 100, 37, 22, radius: 11);
            case 1:
              box(width - 80, 16, 65, 13);
              for (var row = 0; row < 3; row++) {
                final offset = 43.0 + row * 39;
                box(14, offset, width * .39, 11);
                box(14, offset + 16, width * .31, 8);
                box(width - 23, offset + 7, 8, 13);
                if (row < 2) box(14, offset + 30, width - 28, 1);
              }
            case 2:
              field(43);
              field(97);
              box(14, 156, width * .53, 12);
            case 3:
              box(43, 36, width * .45, 10);
              box(width - 27, 25, 10, 10);
          }
        case LoadingSkeletonLayout.invoiceDetail:
          panel(spacing: 8);
          if (index % 4 == 1) {
            field(9);
          } else {
            title();
            values(
                39,
                index % 4 == 2
                    ? 5
                    : index % 4 == 3
                        ? 3
                        : 1);
          }
        case LoadingSkeletonLayout.analytics:
          panel();
          if (index % 3 == 1) {
            chips(18, 2);
            values(57, 1);
          } else {
            title();
            if (index % 3 == 0) {
              final diameter = math.min(width * .44, 124.0);
              if (diameter > 0) {
                final ring = Paint()
                  ..color = block.color
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 15;
                canvas.save();
                canvas.clipRect(
                    Rect.fromLTWH(x, y, width, rowHeight * textScale));
                canvas.drawCircle(Offset(x + width / 2, y + 108 * textScale),
                    diameter / 2, ring);
                canvas.restore();
              }
              chips(172, 4);
            } else {
              for (var bar = 0; bar < 8; bar++) {
                final height = 28.0 + (bar * 37) % 77;
                box(20 + (width - 48) / 8 * bar, 147 - height, width / 18,
                    height);
              }
            }
          }
        case LoadingSkeletonLayout.masters:
          panel();
          if (index % 4 == 2) {
            box(14, 15, 15, 15);
            box(41, 16, width * .40, 12);
          } else {
            title();
            values(44, index % 4 == 3 ? 3 : 2);
          }
        case LoadingSkeletonLayout.financial:
          if (index == 0) title(top: 8);
          values(index == 0 ? 30 : 11, 2);
        case LoadingSkeletonLayout.image:
          break;
      }
      if ((index + 1) % columns == 0) y += rowHeight * textScale;
    }
  }

  @override
  bool shouldRepaint(_SkeletonPainter oldDelegate) =>
      oldDelegate.pulse != pulse ||
      oldDelegate.colors != colors ||
      oldDelegate.layout != layout ||
      oldDelegate.count != count ||
      oldDelegate.columns != columns ||
      oldDelegate.textScale != textScale;
}
