// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../models/heart_correction.dart';
import '../theme/app_theme.dart';

/// Edits how much of the current heart rate's swing is retained.
class HeartCorrectionSlider extends StatefulWidget {
  const HeartCorrectionSlider({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final HeartCorrection value;
  final ValueChanged<HeartCorrection>? onChanged;

  @override
  State<HeartCorrectionSlider> createState() => _HeartCorrectionSliderState();
}

class _HeartCorrectionSliderState extends State<HeartCorrectionSlider> {
  final _focus = FocusNode();
  static const _trackHeight = 12.0;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  String _label(HeartCorrection value) =>
      value.corrected ? value.percent : '${value.percent} (원본)';

  void _select(HeartCorrection value) {
    _focus.requestFocus();
    widget.onChanged?.call(value);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final labelWidth = (constraints.maxWidth / 4).clamp(0.0, 100.0);
      // The discrete Slider places the endpoint ticks half a track height
      // inside the ends of its rounded track.
      final trackInset = (labelWidth - _trackHeight) / 2;
      return Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final value in HeartCorrection.values)
                SizedBox(
                  width: labelWidth,
                  child: Semantics(
                    selected: widget.value == value,
                    button: true,
                    child: InkWell(
                      key: ValueKey('heart-correction-${value.name}'),
                      borderRadius: const BorderRadius.all(AppSpace.r8),
                      canRequestFocus: false,
                      onTap: widget.onChanged == null
                          ? null
                          : () => _select(value),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          _label(value),
                          textAlign: TextAlign.center,
                          style: AppType.caption.copyWith(
                            color: widget.value == value
                                ? AppColors.brandInk
                                : AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(
            height: 38,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: _trackHeight,
                trackShape: const _CorrectionTrackShape(),
                thumbShape: const _CorrectionThumbShape(),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 17),
                overlayColor: AppColors.tintSurface.withValues(alpha: .65),
                activeTickMarkColor: AppColors.cardBg,
                inactiveTickMarkColor: AppColors.brandInk,
                tickMarkShape: const RoundSliderTickMarkShape(
                  tickMarkRadius: 2,
                ),
                showValueIndicator: ShowValueIndicator.never,
              ),
              child: Slider(
                key: const ValueKey('heart-correction-slider'),
                focusNode: _focus,
                padding: EdgeInsets.symmetric(
                  horizontal: trackInset.clamp(0.0, double.infinity),
                ),
                min: 0,
                max: (HeartCorrection.values.length - 1).toDouble(),
                divisions: HeartCorrection.values.length - 1,
                value: widget.value.index.toDouble(),
                semanticFormatterCallback: (index) =>
                    '심박 보정 ${_label(HeartCorrection.values[index.round()])}',
                onChangeStart: (_) => _focus.requestFocus(),
                onChanged: widget.onChanged == null
                    ? null
                    : (index) => widget.onChanged!(
                        HeartCorrection.values[index.round()],
                      ),
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '강한 보정',
                style: AppType.caption.copyWith(color: AppColors.brandInk),
              ),
              Text(
                '원본값',
                style: AppType.caption.copyWith(color: AppColors.textSecondary),
              ),
            ],
          ),
        ],
      );
    },
  );
}

class _CorrectionTrackShape extends RoundedRectSliderTrackShape {
  const _CorrectionTrackShape();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    // The strength scale stays fixed while the selection moves.
    final gradient = LinearGradient(
      begin: textDirection == TextDirection.ltr
          ? Alignment.centerLeft
          : Alignment.centerRight,
      end: textDirection == TextDirection.ltr
          ? Alignment.centerRight
          : Alignment.centerLeft,
      colors: const [AppColors.floorBtnSelected, AppColors.cardBorder],
    );
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
      Paint()..shader = gradient.createShader(rect),
    );
  }
}

class _CorrectionThumbShape extends RoundSliderThumbShape {
  const _CorrectionThumbShape() : super(enabledThumbRadius: 9.5);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    context.canvas.drawCircle(
      center,
      enabledThumbRadius,
      Paint()..color = AppColors.brandInk,
    );
    context.canvas.drawCircle(
      center,
      enabledThumbRadius - 2.5,
      Paint()..color = AppColors.cardBg,
    );
  }
}
