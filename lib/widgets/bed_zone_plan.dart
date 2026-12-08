import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';

part 'bed_zone_height_view.dart';

/// Floor coordinates in metres, looking down from the ceiling. Negative y is
/// the front of the bed. Imported profiles keep valid values without rounding.
@immutable
class BedZone {
  const BedZone._(this.bounds, this.margin, this.bedHeight);

  static const limit = 3.0;
  static const minWidth = .5;
  static const minLength = 1.0;
  static const step = .05;
  static const maxMargin = 5.0;
  static const maxBedHeight = 1.2;
  static const defaults = BedZone._(Rect.fromLTRB(-.5, -1, .5, 1), .15, .6);

  factory BedZone.fromGeometry(Map<String, double>? values) {
    double read(String key, double fallback) {
      final value = values?[key];
      return value != null && value.isFinite ? value : fallback;
    }

    final (left, right) = _fit(
      read('left', defaults.bounds.left),
      read('right', defaults.bounds.right),
      minWidth,
      defaults.bounds.left,
      defaults.bounds.right,
    );
    final (front, back) = _fit(
      read('front', defaults.bounds.top),
      read('back', defaults.bounds.bottom),
      minLength,
      defaults.bounds.top,
      defaults.bounds.bottom,
    );
    return BedZone._(
      Rect.fromLTRB(left, front, right, back),
      read('margin', defaults.margin).clamp(0, maxMargin),
      read('bed_height', defaults.bedHeight).clamp(0, maxBedHeight),
    );
  }

  static (double, double) _fit(
    double low,
    double high,
    double minimum,
    double defaultLow,
    double defaultHigh,
  ) {
    if (low >= high) return (defaultLow, defaultHigh);
    final size = high - low;
    if (low >= -limit && high <= limit && size >= minimum - 1e-9) {
      return (low, high);
    }
    final fittedSize = size.clamp(minimum, limit * 2);
    final start = (low / 2 + high / 2 - fittedSize / 2).clamp(
      -limit,
      limit - fittedSize,
    );
    return (start, start + fittedSize);
  }

  final Rect bounds;
  final double margin;
  final double bedHeight;

  Map<String, double> toGeometry() => {
    'left': bounds.left,
    'right': bounds.right,
    'front': bounds.top,
    'back': bounds.bottom,
    'margin': margin,
    'bed_height': bedHeight,
  };

  BedZone withMargin(double value) =>
      BedZone._(bounds, _snap(value).clamp(0, maxMargin), bedHeight);

  BedZone withBedHeight(double value) =>
      BedZone._(bounds, margin, _snap(value).clamp(0, maxBedHeight));

  BedZone moveBy(Offset delta) => _edit(
    bounds.shift(
      Offset(
        _shift(bounds.left, bounds.right, delta.dx),
        _shift(bounds.top, bounds.bottom, delta.dy),
      ),
    ),
  );

  BedZone _resize(Offset delta, _BedHandle handle) => _edit(
    Rect.fromLTRB(
      handle.x < 0
          ? _edge(bounds.left, delta.dx, -limit, bounds.right - minWidth)
          : bounds.left,
      handle.y < 0
          ? _edge(bounds.top, delta.dy, -limit, bounds.bottom - minLength)
          : bounds.top,
      handle.x > 0
          ? _edge(bounds.right, delta.dx, bounds.left + minWidth, limit)
          : bounds.right,
      handle.y > 0
          ? _edge(bounds.bottom, delta.dy, bounds.top + minLength, limit)
          : bounds.bottom,
    ),
  );

  BedZone _edit(Rect next) =>
      next == bounds ? this : BedZone._(next, margin, bedHeight);

  static double _snap(double value) => (value / step).round() / 20;
  static double _edge(double initial, double delta, double low, double high) =>
      delta == 0 ? initial : _snap(initial + delta).clamp(low, high);
  static double _shift(double low, double high, double delta) => delta == 0
      ? 0
      : _snap(low + delta).clamp(-limit, limit - (high - low)) - low;
}

class BedZonePlan extends StatefulWidget {
  const BedZonePlan({
    super.key,
    required this.zone,
    required this.onChanged,
    this.overview = false,
    this.fitRevision = 0,
    this.showHeight = false,
    this.radarHeight,
  });

  final BedZone zone;
  final ValueChanged<BedZone>? onChanged;
  final bool overview;
  final int fitRevision;
  final bool showHeight;
  final double? radarHeight;

  @override
  State<BedZonePlan> createState() => _BedZonePlanState();
}

class _BedZonePlanState extends State<BedZonePlan>
    with SingleTickerProviderStateMixin {
  static const _heightTransitionDuration = Duration(milliseconds: 300);
  Timer? _heightTransitionDeadline;
  late final _heightTransition = AnimationController(
    vsync: this,
    duration: _heightTransitionDuration,
    value: widget.showHeight ? 1 : 0,
  );
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce == _reduceMotion) return;
    _reduceMotion = reduce;

    if (reduce) {
      _heightTransitionDeadline?.cancel();
      _heightTransition.value = widget.showHeight ? 1 : 0;
    }
  }

  void _changePerspective() {
    _heightTransitionDeadline?.cancel();
    final target = widget.showHeight ? 1.0 : 0.0;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    // Windows can paint input-driven frames while its inactive window does
    // not advance the animation promptly. Paint the requested view on the
    // first frame in that case rather than relying on a later tick.
    if (_reduceMotion ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      _heightTransition.value = target;
    } else {
      _heightTransition.animateTo(target, curve: Curves.easeInOutCubic);
      // A window may not receive regular animation ticks while inactive.
      // Keep the eased transition when frames arrive, but settle the view
      // by its wall-clock deadline so the next paint cannot stay half tilted.
      _heightTransitionDeadline = Timer(_heightTransitionDuration, () {
        if (mounted && _heightTransition.value != target) {
          _heightTransition.value = target;
        }
      });
    }
  }

  final _focus = FocusNode(debugLabel: '침대 평면도');
  late BedZone _frame = widget.zone;
  _Drag? _drag;
  _BedHandle? _hover;

  @override
  void dispose() {
    _heightTransitionDeadline?.cancel();
    _heightTransition.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(BedZonePlan oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showHeight != oldWidget.showHeight) {
      _changePerspective();
      if (widget.showHeight) _drag = null;
    }
    if (widget.fitRevision != oldWidget.fitRevision ||
        widget.overview != oldWidget.overview) {
      _frame = widget.zone;
      _hover = null;
    }
    if (widget.onChanged == null) {
      _drag = null;
      _hover = null;
    }
  }

  KeyEventResult _nudge(FocusNode node, KeyEvent event) {
    final change = widget.onChanged;
    if (event is KeyUpEvent ||
        change == null ||
        _drag != null ||
        _heightTransition.value > 0) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    const step = BedZone.step;
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => const Offset(-step, 0),
      LogicalKeyboardKey.arrowRight => const Offset(step, 0),
      LogicalKeyboardKey.arrowUp => const Offset(0, -step),
      LogicalKeyboardKey.arrowDown => const Offset(0, step),
      _ => null,
    };
    if (delta == null) return KeyEventResult.ignored;
    change(widget.zone.moveBy(delta));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.onChanged != null;
    return Semantics(
      label: active
          ? '침대 평면도. 침대를 끌어 이동하고 모서리로 크기를 조정하세요. 방향키로 5센티미터씩 이동합니다.'
          : '침대 평면도. 편집할 수 없습니다.',
      child: Focus(
        focusNode: _focus,
        canRequestFocus: active,
        onFocusChange: (_) => setState(() {}),
        onKeyEvent: _nudge,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFFF5F8FF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _focus.hasFocus
                  ? AppColors.sidebarActiveBg
                  : AppColors.cardBorder,
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Use the last explicit fit, never the live draft, so the floor
              // stays fixed while editing and after the pointer is released.
              final projection = BedPlanProjection(
                constraints.biggest,
                _frame,
                overview: widget.overview,
              );
              final bed = projection.rect(widget.zone.bounds);
              return MouseRegion(
                cursor: _drag?.handle == _BedHandle.move
                    ? SystemMouseCursors.grabbing
                    : (_drag?.handle ?? _hover)?.cursor ?? MouseCursor.defer,
                onEnter: !active
                    ? null
                    : (event) =>
                          _setHover(_BedHandle.hit(bed, event.localPosition)),
                onHover: !active
                    ? null
                    : (event) =>
                          _setHover(_BedHandle.hit(bed, event.localPosition)),
                onExit: (_) => _setHover(null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onTapUp: !active
                      ? null
                      : (details) {
                          if (_BedHandle.hit(bed, details.localPosition) !=
                              null) {
                            _focus.requestFocus();
                          }
                        },
                  onPanStart: !active
                      ? null
                      : (details) {
                          if (_heightTransition.value > 0) return;
                          final handle = _BedHandle.hit(
                            bed,
                            details.localPosition,
                          );
                          if (handle == null) return;
                          _focus.requestFocus();
                          setState(
                            () => _drag = _Drag(
                              handle,
                              widget.zone,
                              details.localPosition,
                              projection,
                            ),
                          );
                        },
                  onPanUpdate: !active
                      ? null
                      : (details) {
                          final drag = _drag;
                          if (drag == null) return;
                          final delta =
                              (details.localPosition - drag.origin) /
                              drag.view.pixelsPerMetre;
                          final zone = drag.handle == _BedHandle.move
                              ? drag.zone.moveBy(delta)
                              : drag.zone._resize(delta, drag.handle);
                          widget.onChanged!(zone);
                        },
                  onPanEnd: !active ? null : (_) => _endDrag(),
                  onPanCancel: !active ? null : _endDrag,
                  child: AnimatedBuilder(
                    animation: _heightTransition,
                    builder: (context, child) {
                      final perspective = _heightTransition.value;
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          CustomPaint(
                            painter: BedZonePlanPainter(
                              widget.zone,
                              projection,
                              active,
                              _focus.hasFocus,
                              perspective: perspective,
                              radarHeight: widget.radarHeight,
                            ),
                          ),
                          if (perspective > 0)
                            Positioned(
                              top: 12,
                              right: 16,
                              child: IgnorePointer(
                                child: Opacity(
                                  opacity: (perspective * 2).clamp(0, 1),
                                  child: _HeightLegend(
                                    bedHeight: widget.zone.bedHeight,
                                    radarHeight: widget.radarHeight,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _setHover(_BedHandle? value) {
    if (_hover != value) setState(() => _hover = value);
  }

  void _endDrag() {
    if (_drag == null) return;
    setState(() {
      _drag = null;
      _hover = null;
    });
  }
}

class _Drag {
  const _Drag(this.handle, this.zone, this.origin, this.view);
  final _BedHandle handle;
  final BedZone zone;
  final Offset origin;
  final BedPlanProjection view;
}

enum _BedHandle {
  move(0, 0, SystemMouseCursors.grab),
  left(-1, 0, SystemMouseCursors.resizeLeftRight),
  right(1, 0, SystemMouseCursors.resizeLeftRight),
  top(0, -1, SystemMouseCursors.resizeUpDown),
  bottom(0, 1, SystemMouseCursors.resizeUpDown),
  topLeft(-1, -1, SystemMouseCursors.resizeUpLeftDownRight),
  topRight(1, -1, SystemMouseCursors.resizeUpRightDownLeft),
  bottomLeft(-1, 1, SystemMouseCursors.resizeUpRightDownLeft),
  bottomRight(1, 1, SystemMouseCursors.resizeUpLeftDownRight);

  const _BedHandle(this.x, this.y, this.cursor);
  final int x;
  final int y;
  final MouseCursor cursor;

  static const visualSize = 14.0;
  static const hitRadius = 14.0;
  static const corners = [topLeft, topRight, bottomLeft, bottomRight];

  // Offset tightly spaced marks slightly apart in full-room view. Reserve a
  // central grab area so overlapping handles don't swallow the entire bed.
  Offset grip(Rect bed) =>
      bed.center +
      Offset(x * math.max(12, bed.width / 2), y * math.max(12, bed.height / 2));

  static _BedHandle? hit(Rect bed, Offset pointer) {
    final core = Rect.fromCenter(
      center: bed.center,
      width: math.min(20, bed.width * .5),
      height: math.min(24, bed.height * .5),
    );
    if (core.contains(pointer)) return move;
    _BedHandle? nearest;
    var distance = double.infinity;
    for (final handle in corners) {
      final delta = pointer - handle.grip(bed);
      if (delta.dx.abs() <= hitRadius &&
          delta.dy.abs() <= hitRadius &&
          delta.distanceSquared < distance) {
        distance = delta.distanceSquared;
        nearest = handle;
      }
    }
    if (nearest != null) return nearest;
    if (!bed.inflate(hitRadius).contains(pointer)) return null;
    final tx = math.min(hitRadius, bed.width / 3);
    final ty = math.min(hitRadius, bed.height / 3);
    if ((pointer.dx - bed.left).abs() <= tx) return left;
    if ((pointer.dx - bed.right).abs() <= tx) return right;
    if ((pointer.dy - bed.top).abs() <= ty) return top;
    if ((pointer.dy - bed.bottom).abs() <= ty) return bottom;
    return bed.contains(pointer) ? move : null;
  }
}

/// Projection shared by painting, drag hit testing and viewport tests. All
/// geometry remains in metres, regardless of the viewing mode.
class BedPlanProjection {
  BedPlanProjection(Size size, BedZone frame, {required bool overview})
    : plot = Rect.fromCenter(
        center: size.center(Offset.zero),
        width: math.max(1, size.width - 98),
        height: math.max(1, size.height - 48),
      ),
      _requested = overview
          ? Rect.fromCircle(
              center: Offset.zero,
              radius: BedZone.limit + frame.margin,
            )
          : frame.bounds
                .inflate(frame.margin + .6)
                .expandToInclude(const Rect.fromLTRB(-.6, -.6, .6, .6));

  final Rect plot;
  final Rect _requested;
  late final double pixelsPerMetre = math.min(
    plot.width / _requested.width,
    plot.height / _requested.height,
  );
  late final Rect world = Rect.fromCenter(
    center: _requested.center,
    width: plot.width / pixelsPerMetre,
    height: plot.height / pixelsPerMetre,
  );

  Offset point(double x, double y) =>
      plot.center + (Offset(x, y) - world.center) * pixelsPerMetre;

  Rect rect(Rect value) => Rect.fromPoints(
    point(value.left, value.top),
    point(value.right, value.bottom),
  );
}

@visibleForTesting
class BedZonePlanPainter extends CustomPainter {
  const BedZonePlanPainter(
    this.zone,
    this.map,
    this.active,
    this.focused, {
    this.perspective = 0,
    this.radarHeight,
  });

  final BedZone zone;
  final BedPlanProjection map;
  final bool active;
  final bool focused;
  final double perspective;
  final double? radarHeight;

  static const _ink = Color(0xFF475879);
  static const _axis = Color(0xFF8EA0C4);
  static const _grid = Color(0xFFD8E2F2);
  static const _edge = Color(0xFF8295BF);
  static const _bed = Color(0xFF3458C8);
  static const _margin = Color(0xFF526DE0);

  @override
  void paint(Canvas canvas, Size size) {
    if (perspective > 0) {
      _HeightScene(
        map,
        zone,
        radarHeight,
        perspective,
      ).paint(canvas, _drawRadar);
      return;
    }
    final plot = map.plot;
    final world = map.world;
    final zoneLimit = map.rect(const Rect.fromLTRB(-3, -3, 3, 3));
    canvas.save();
    canvas.clipRect(plot);
    canvas.drawRect(plot, Paint()..color = const Color(0xFFEFF4FE));
    canvas.drawRect(zoneLimit, Paint()..color = const Color(0xFFFAFCFF));
    final grid = Paint()..color = _grid;
    for (var x = world.left.ceil(); x <= world.right.floor(); x++) {
      if (x == 0) continue;
      canvas.drawLine(
        map.point(x.toDouble(), world.top),
        map.point(x.toDouble(), world.bottom),
        grid,
      );
    }
    for (var y = world.top.ceil(); y <= world.bottom.floor(); y++) {
      if (y == 0) continue;
      canvas.drawLine(
        map.point(world.left, y.toDouble()),
        map.point(world.right, y.toDouble()),
        grid,
      );
    }
    final axisPaint = Paint()..color = _axis;
    canvas.drawLine(
      map.point(world.left, 0),
      map.point(world.right, 0),
      axisPaint,
    );
    canvas.drawLine(
      map.point(0, world.top),
      map.point(0, world.bottom),
      axisPaint,
    );
    canvas.drawRect(
      zoneLimit,
      Paint()
        ..color = _edge
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    final bed = map.rect(zone.bounds);
    if (zone.margin > 0) {
      _drawMargin(canvas, bed.inflate(zone.margin * map.pixelsPerMetre));
    }
    _drawBed(canvas, bed);
    final radar = map.point(0, 0);
    final safe = plot.deflate(14);
    if (safe.contains(radar) || safe.isEmpty) {
      _drawRadar(canvas, radar);
    } else {
      _drawRadarDirection(canvas, radar, safe);
    }
    canvas.restore();

    _text(canvas, '앞 (−Y)', Offset(plot.center.dx, plot.top - 13));
    _text(canvas, '뒤 (+Y)', Offset(plot.center.dx, plot.bottom + 13));
    _text(canvas, '왼쪽', Offset(plot.left - 24, plot.center.dy - 7));
    _text(canvas, '(−X)', Offset(plot.left - 24, plot.center.dy + 7));
    _text(canvas, '오른쪽', Offset(plot.right + 24, plot.center.dy - 7));
    _text(canvas, '(+X)', Offset(plot.right + 24, plot.center.dy + 7));
  }

  void _drawRadarDirection(Canvas canvas, Offset radar, Rect safe) {
    final edge = Offset(
      radar.dx.clamp(safe.left, safe.right),
      radar.dy.clamp(safe.top, safe.bottom),
    );
    final difference = radar - edge;
    if (difference.distance == 0) {
      _drawRadar(canvas, edge);
      return;
    }
    final direction = difference / difference.distance;
    final side = Offset(-direction.dy, direction.dx);
    _drawRadar(canvas, edge - direction * 11);
    final arrow = Path()
      ..moveTo(edge.dx + direction.dx * 6, edge.dy + direction.dy * 6)
      ..lineTo(edge.dx + side.dx * 4, edge.dy + side.dy * 4)
      ..lineTo(edge.dx - side.dx * 4, edge.dy - side.dy * 4)
      ..close();
    canvas.drawPath(arrow, Paint()..color = AppColors.floorBtnSelected);
  }

  void _drawMargin(Canvas canvas, Rect limits) {
    final shape = RRect.fromRectXY(limits, 6, 6);
    canvas.drawRRect(shape, Paint()..color = const Color(0x214A64DA));
    final stroke = Paint()
      ..color = active ? _margin : _edge
      ..strokeWidth = 1.35
      ..style = PaintingStyle.stroke;
    final outline = Path()..addRRect(shape);
    for (final metric in outline.computeMetrics()) {
      for (double i = 0; i < metric.length; i += 7) {
        canvas.drawPath(
          metric.extractPath(i, math.min(i + 4, metric.length)),
          stroke,
        );
      }
    }
  }

  void _drawBed(Canvas canvas, Rect bed) {
    final width = bed.width;
    final length = bed.height;
    final body = RRect.fromRectXY(bed, 5, 5);
    final blue = active ? _bed : _edge;
    canvas.drawRRect(
      body.shift(const Offset(0, 1.5)),
      Paint()..color = const Color(0x2437569A),
    );
    canvas.drawRRect(body, Paint()..color = const Color(0xFFBDD0FF));
    final head = Rect.fromLTWH(
      bed.left + width * .12,
      bed.top + length * .10,
      width * .76,
      length * .22,
    );
    final pillow = RRect.fromRectXY(head, 3.5, 3.5);
    canvas.drawRRect(pillow, Paint()..color = const Color(0xFFFFFFFF));
    final cover = Rect.fromLTWH(
      bed.left + width * .08,
      bed.top + length * .40,
      width * .84,
      length * .54,
    );
    canvas.drawRRect(
      RRect.fromRectXY(cover, 3, 3),
      Paint()..color = const Color(0xFF9FB8F4),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..color = blue
        ..style = PaintingStyle.stroke
        ..strokeWidth = focused ? 2 : 1.5,
    );

    if (!active) return;
    for (final handle in _BedHandle.corners) {
      final point = handle.grip(bed);
      final grip = RRect.fromRectXY(
        Rect.fromCenter(
          center: point,
          width: _BedHandle.visualSize,
          height: _BedHandle.visualSize,
        ),
        3,
        3,
      );
      canvas.drawRRect(
        grip.shift(const Offset(0, 1)),
        Paint()..color = const Color(0x3437569A),
      );
      canvas.drawRRect(grip, Paint()..color = const Color(0xFFFFFFFF));
      canvas.drawRRect(
        grip,
        Paint()
          ..color = blue
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
    }
  }

  void _drawRadar(Canvas canvas, Offset position) {
    canvas.drawCircle(position, 8, Paint()..color = const Color(0xFFFFFFFF));
    final stroke = Paint()
      ..color = AppColors.floorBtnSelected
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(position, 7.5, stroke);
    for (final radius in [3.5, 5.5]) {
      final bounds = Rect.fromCircle(center: position, radius: radius);
      canvas.drawArc(bounds, -.72, 1.44, false, stroke);
      canvas.drawArc(bounds, math.pi - .72, 1.44, false, stroke);
    }
    canvas.drawCircle(
      position,
      1.4,
      Paint()..color = AppColors.floorBtnSelected,
    );
  }

  void _text(Canvas canvas, String text, Offset position) {
    final label = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: _ink,
          fontFamily: 'NotoSansKR',
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, position - Offset(label.width / 2, label.height / 2));
    label.dispose();
  }

  @override
  bool shouldRepaint(covariant BedZonePlanPainter oldDelegate) =>
      oldDelegate.zone != zone ||
      oldDelegate.map.plot != map.plot ||
      oldDelegate.map.world != map.world ||
      oldDelegate.active != active ||
      oldDelegate.focused != focused ||
      oldDelegate.perspective != perspective ||
      oldDelegate.radarHeight != radarHeight;
}
