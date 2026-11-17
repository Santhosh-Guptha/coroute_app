import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'fit_row_spec.dart';

export 'fit_row_spec.dart';

/// v3.63: children side by side in equal widths ONLY when every child's full, one-line content fits its share;
/// otherwise stacked full width. Measured at layout time with the real fonts and the phone's text size and display
/// size, so no label is ever cut ("Ride s…") on small phones, with big text or with a large display size.
///
/// The decision itself is pure ([FitRowSpec.fits], tested in test/fit_row_363_test.dart).
class FitRow extends MultiChildRenderObjectWidget {
  final double gap;
  final double runGap;

  /// Always stacked (a small phone or big text where full-width thumb targets are wanted anyway).
  final bool forceStack;
  const FitRow({super.key, required super.children, this.gap = 8, this.runGap = 8, this.forceStack = false});

  @override
  RenderFitRow createRenderObject(BuildContext context) => RenderFitRow(gap: gap, runGap: runGap, forceStack: forceStack);

  @override
  void updateRenderObject(BuildContext context, RenderFitRow renderObject) {
    renderObject
      ..gap = gap
      ..runGap = runGap
      ..forceStack = forceStack;
  }
}

class _FitRowData extends ContainerBoxParentData<RenderBox> {}

// ignore_for_file: prefer_initializing_formals
class RenderFitRow extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _FitRowData>, RenderBoxContainerDefaultsMixin<RenderBox, _FitRowData> {
  RenderFitRow({required double gap, required double runGap, bool forceStack = false})
      : _gap = gap,
        _runGap = runGap,
        _forceStack = forceStack;

  bool _forceStack;
  bool get forceStack => _forceStack;
  set forceStack(bool v) {
    if (v == _forceStack) return;
    _forceStack = v;
    markNeedsLayout();
  }

  double _gap;
  double get gap => _gap;
  set gap(double v) {
    if (v == _gap) return;
    _gap = v;
    markNeedsLayout();
  }

  double _runGap;
  double get runGap => _runGap;
  set runGap(double v) {
    if (v == _runGap) return;
    _runGap = v;
    markNeedsLayout();
  }

  /// Whether the last layout stacked the children (for tests and semantics).
  bool stacked = false;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FitRowData) child.parentData = _FitRowData();
  }

  List<RenderBox> get _kids {
    final out = <RenderBox>[];
    var c = firstChild;
    while (c != null) {
      out.add(c);
      c = childAfter(c);
    }
    return out;
  }

  bool _fits(double width) {
    final kids = _kids;
    if (_forceStack && kids.length > 1) return false;
    return FitRowSpec.fits([for (final k in kids) k.getMaxIntrinsicWidth(double.infinity)], width, gap);
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    var m = 0.0;
    for (final k in _kids) {
      m = math.max(m, k.getMinIntrinsicWidth(height));
    }
    return m;
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final kids = _kids;
    if (kids.isEmpty) return 0;
    var s = 0.0;
    for (final k in kids) {
      s += k.getMaxIntrinsicWidth(height);
    }
    return s + gap * (kids.length - 1);
  }

  @override
  double computeMinIntrinsicHeight(double width) => _heightFor(width);
  @override
  double computeMaxIntrinsicHeight(double width) => _heightFor(width);

  double _heightFor(double width) {
    final kids = _kids;
    if (kids.isEmpty) return 0;
    if (_fits(width)) {
      final share = (width - gap * (kids.length - 1)) / kids.length;
      var h = 0.0;
      for (final k in kids) {
        h = math.max(h, k.getMaxIntrinsicHeight(share));
      }
      return h;
    }
    var h = 0.0;
    for (final k in kids) {
      h += k.getMaxIntrinsicHeight(width);
    }
    return h + runGap * (kids.length - 1);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final w = constraints.maxWidth.isFinite ? constraints.maxWidth : computeMaxIntrinsicWidth(double.infinity);
    return constraints.constrain(Size(w, _heightFor(w)));
  }

  @override
  void performLayout() {
    final kids = _kids;
    final width = constraints.maxWidth.isFinite ? constraints.maxWidth : computeMaxIntrinsicWidth(double.infinity);
    if (kids.isEmpty) {
      size = constraints.constrain(Size(width, 0));
      return;
    }
    stacked = !_fits(width);
    if (!stacked) {
      final share = (width - gap * (kids.length - 1)) / kids.length;
      var h = 0.0;
      for (final k in kids) {
        k.layout(BoxConstraints.tightFor(width: share), parentUsesSize: true);
        h = math.max(h, k.size.height);
      }
      // Same height for every button in the row; each is laid out again at that height.
      var x = 0.0;
      for (final k in kids) {
        k.layout(BoxConstraints.tightFor(width: share, height: h), parentUsesSize: true);
        (k.parentData as _FitRowData).offset = Offset(x, 0);
        x += share + gap;
      }
      size = constraints.constrain(Size(width, h));
    } else {
      var y = 0.0;
      for (var i = 0; i < kids.length; i++) {
        final k = kids[i];
        k.layout(BoxConstraints(minWidth: width, maxWidth: width), parentUsesSize: true);
        (k.parentData as _FitRowData).offset = Offset(0, y);
        y += k.size.height + (i < kids.length - 1 ? runGap : 0);
      }
      size = constraints.constrain(Size(width, y));
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => defaultHitTestChildren(result, position: position);
}
