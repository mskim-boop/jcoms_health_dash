import 'dart:math' as math;

import 'package:flutter/gestures.dart';
// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/monitor_settings.dart';
import '../theme/app_theme.dart';

/// A visual editor for the same four boundaries as the precision fields.
class SettingsRangeSlider extends StatelessWidget {
  const SettingsRangeSlider({
    super.key,
    required this.metric,
    required this.title,
    required this.unit,
    required this.range,
    required this.enabled,
    required this.onChanged,
  });

  static const boundaryLabels = ['위험 미만', '주의 미만', '주의 초과', '위험 초과'];
  static const _bandLabels = ['위험', '주의', '정상', '주의', '위험'];
  static const _bandInks = [
    AppColors.statusRed,
    AppColors.statusOrange,
    AppColors.brandInk,
    AppColors.statusOrange,
    AppColors.statusRed,
  ];
  static const _handleInks = [
    AppColors.statusRed,
    AppColors.statusOrange,
    AppColors.statusOrange,
    AppColors.statusRed,
  ];
  static const _trackInset = 20.0;
  static const _handleWidth = 32.0;

  final int metric;
  final String title;
  final String unit;
  final VitalRange range;
  final bool enabled;
  final void Function(int index, double value) onChanged;

  double? _constrain(int index, double candidate, {required bool integer}) {
    final values = range.boundaries;
    if (integer) {
      // Pointer edits use integers even if the adjacent precision field has
      // a fraction. The two normal boundaries may share the same value.
      final low = switch (index) {
        0 => 0.0,
        2 => values[1].ceilToDouble(),
        _ => values[index - 1].floorToDouble() + 1,
      };
      final high = switch (index) {
        1 => values[2].floorToDouble(),
        3 => double.maxFinite,
        _ => values[index + 1].ceilToDouble() - 1,
      };
      if (low > high) return null;
      candidate = candidate.roundToDouble().clamp(low, high).toDouble();
    }
    if (candidate == values[index]) return null;
    values[index] = candidate;
    return VitalRange(values[0], values[1], values[2], values[3]).isValid
        ? candidate
        : null;
  }

  static String _label(double value) => value == value.truncateToDouble()
      ? value.toStringAsFixed(0)
      : value.toString();

  // Maintain distinct pointer targets (and legible captions) even when two
  // values are identical or an outlier compresses part of the scale.
  static List<double> _spread(
    List<double> points,
    double left,
    double right,
    double preferredGap,
  ) {
    final gap = math.min(preferredGap, (right - left) / (points.length - 1));
    final centers = [for (final point in points) point.clamp(left, right)];
    for (var i = 0; i < centers.length; i++) {
      final lower = i == 0 ? left : centers[i - 1] + gap;
      final upper = right - gap * (centers.length - i - 1);
      centers[i] = centers[i].clamp(math.min(lower, upper), upper);
    }
    return centers.map((x) => x.toDouble()).toList();
  }

  @override
  Widget build(BuildContext context) {
    final values = range.boundaries;
    final start = math.min(metric == 0 ? 30.0 : 5.0, values.first);
    final end = math.max(metric == 0 ? 150.0 : 40.0, values.last);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final left = math.min(_trackInset, width / 4);
        final right = width - left;
        final scale = (end - start) / (right - left);
        final x = [
          left,
          for (final value in values)
            left + (value - start) / (end - start) * (right - left),
          right,
        ];
        final labelWidth = math.min(42.0, width / 5);
        final bandLabels = _spread(
          [for (var i = 0; i < 5; i++) (x[i] + x[i + 1]) / 2],
          labelWidth / 2,
          width - labelWidth / 2,
          labelWidth,
        );
        final targets = _spread(
          x.sublist(1, 5),
          _handleWidth / 2,
          math.max(_handleWidth / 2, width - _handleWidth / 2),
          _handleWidth,
        );
        final valueWidth = math.min(64.0, width / 4);
        final valueLabels = _spread(
          targets,
          valueWidth / 2,
          width - valueWidth / 2,
          math.min(valueWidth, _handleWidth),
        );
        return FocusTraversalGroup(
          policy: WidgetOrderTraversalPolicy(),
          child: SizedBox(
            height: 77,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // Color boundaries are at the true values, independently of
                // small visual adjustments that keep the handles usable.
                Positioned(
                  top: 26,
                  left: left,
                  right: left,
                  height: 12,
                  child: ClipRRect(
                    borderRadius: const BorderRadius.all(AppSpace.r8),
                    child: Row(
                      children: [
                        for (var i = 0; i < 5; i++)
                          Container(
                            width: math.max(0, x[i + 1] - x[i]),
                            decoration: _bandDecoration(i),
                          ),
                      ],
                    ),
                  ),
                ),
                for (var i = 0; i < _bandLabels.length; i++)
                  Positioned(
                    top: 0,
                    left: bandLabels[i] - labelWidth / 2,
                    width: labelWidth,
                    height: 17,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _bandLabels[i],
                        style: AppType.caption.copyWith(color: _bandInks[i]),
                      ),
                    ),
                  ),
                for (var i = 0; i < values.length; i++) ...[
                  if ((targets[i] - x[i + 1]).abs() > 1)
                    Positioned(
                      top: 23,
                      height: 18,
                      left: x[i + 1] - .5,
                      width: 1,
                      child: ColoredBox(color: _handleInks[i]),
                    ),
                  Positioned(
                    left: targets[i] - _handleWidth / 2,
                    top: 13,
                    width: _handleWidth,
                    height: 38,
                    child: _RangeHandle(
                      key: ValueKey('range-handle-$metric-$i'),
                      label: '$title ${boundaryLabels[i]}',
                      value: values[i],
                      unit: unit,
                      scale: scale,
                      displayMin: start,
                      displayMax: end,
                      ink: _handleInks[i],
                      enabled: enabled,
                      adjust: (value, {required integer}) =>
                          _constrain(i, value, integer: integer),
                      onChanged: (value) => onChanged(i, value),
                    ),
                  ),
                  Positioned(
                    top: 43,
                    left: valueLabels[i] - valueWidth / 2,
                    width: valueWidth,
                    height: 18,
                    child: ExcludeSemantics(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _label(values[i]),
                          style: AppType.caption.copyWith(
                            color: AppColors.textPrimary,
                            fontFeatures: AppType.tabular,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                Positioned(
                  bottom: 0,
                  left: 0,
                  child: Text(
                    '단위: $unit',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static BoxDecoration _bandDecoration(int index) => switch (index) {
    0 => const BoxDecoration(
      gradient: LinearGradient(
        colors: [AppColors.riskSurface, AppColors.riskBorder],
      ),
    ),
    4 => const BoxDecoration(
      gradient: LinearGradient(
        colors: [AppColors.riskBorder, AppColors.riskSurface],
      ),
    ),
    1 || 3 => const BoxDecoration(color: AppColors.watchBorder),
    _ => const BoxDecoration(color: AppColors.floorBtnSelected),
  };
}

class _RangeHandle extends StatefulWidget {
  const _RangeHandle({
    super.key,
    required this.label,
    required this.value,
    required this.unit,
    required this.scale,
    required this.displayMin,
    required this.displayMax,
    required this.ink,
    required this.enabled,
    required this.adjust,
    required this.onChanged,
  });

  final String label;
  final double value;
  final String unit;
  final double scale;
  final double displayMin;
  final double displayMax;
  final Color ink;
  final bool enabled;
  final double? Function(double, {required bool integer}) adjust;
  final ValueChanged<double> onChanged;

  @override
  State<_RangeHandle> createState() => _RangeHandleState();
}

class _RangeHandleState extends State<_RangeHandle> {
  final _focus = FocusNode();
  ({double x, double value, double scale, double min, double max})? _drag;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  double? _next(int direction) => widget.enabled
      ? widget.adjust(widget.value + direction, integer: false)
      : null;

  void _step(int direction) {
    if (_next(direction) case final value?) widget.onChanged(value);
  }

  String _spokenValue(double value) =>
      '${SettingsRangeSlider._label(value)} ${widget.unit}';

  @override
  Widget build(BuildContext context) {
    final decreased = _next(-1);
    final increased = _next(1);
    return Focus(
      focusNode: _focus,
      canRequestFocus: widget.enabled,
      onFocusChange: (_) => setState(() {}),
      onKeyEvent: (node, event) {
        if (!widget.enabled || event is KeyUpEvent) {
          return KeyEventResult.ignored;
        }
        final direction = switch (event.logicalKey) {
          LogicalKeyboardKey.arrowLeft => -1,
          LogicalKeyboardKey.arrowRight => 1,
          _ => 0,
        };
        if (direction == 0) return KeyEventResult.ignored;
        _step(direction);
        return KeyEventResult.handled;
      },
      child: Semantics(
        slider: true,
        enabled: widget.enabled,
        label: widget.label,
        value: _spokenValue(widget.value),
        decreasedValue: decreased == null ? null : _spokenValue(decreased),
        increasedValue: increased == null ? null : _spokenValue(increased),
        onDecrease: decreased == null ? null : () => _step(-1),
        onIncrease: increased == null ? null : () => _step(1),
        child: MouseRegion(
          cursor: widget.enabled
              ? SystemMouseCursors.resizeLeftRight
              : SystemMouseCursors.basic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            dragStartBehavior: DragStartBehavior.down,
            onTap: widget.enabled ? _focus.requestFocus : null,
            onHorizontalDragStart: widget.enabled
                ? (details) {
                    _focus.requestFocus();
                    // Keep the original scale and origin during the gesture so
                    // resizing or crowding the handles never changes the drag.
                    _drag = (
                      x: details.globalPosition.dx,
                      value: widget.value,
                      scale: widget.scale,
                      min: widget.displayMin,
                      max: widget.displayMax,
                    );
                  }
                : null,
            onHorizontalDragUpdate: widget.enabled
                ? (details) {
                    final drag = _drag;
                    if (drag == null) return;
                    final delta =
                        (details.globalPosition.dx - drag.x) * drag.scale;
                    final next = (drag.value + delta).clamp(drag.min, drag.max);
                    final value = widget.adjust(next.toDouble(), integer: true);
                    if (value != null) widget.onChanged(value);
                  }
                : null,
            onHorizontalDragEnd: (_) => _drag = null,
            onHorizontalDragCancel: () => _drag = null,
            child: Center(
              child: Container(
                width: 19,
                height: 19,
                decoration: BoxDecoration(
                  color: AppColors.cardBg,
                  shape: BoxShape.circle,
                  border: Border.all(color: widget.ink, width: 2.5),
                  boxShadow: [
                    if (_focus.hasFocus)
                      const BoxShadow(
                        color: AppColors.floorBtnSelected,
                        spreadRadius: 2,
                      ),
                    if (!_focus.hasFocus)
                      const BoxShadow(
                        color: AppColors.cardBorder,
                        blurRadius: 2,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
