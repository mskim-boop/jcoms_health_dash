part of 'bed_zone_plan.dart';

class _HeightLegend extends StatelessWidget {
  const _HeightLegend({required this.bedHeight, required this.radarHeight});

  final double bedHeight;
  final double? radarHeight;

  @override
  Widget build(BuildContext context) {
    final height = radarHeight;
    return Container(
      key: const ValueKey('bed-zone-height-legend'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFFDFEFF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '3D 높이 미리보기',
            style: TextStyle(
              color: AppColors.floorBtnSelected,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Text('침대 높이 ${_heightNumber(bedHeight)} m', style: _measurement),
          Text(
            height == null || !height.isFinite
                ? '레이더 높이 미입력'
                : '레이더 높이 ${_heightNumber(height)} m',
            style: _measurement,
          ),
        ],
      ),
    );
  }

  static const _measurement = TextStyle(
    color: AppColors.textPrimary,
    fontSize: 12,
    height: 1.5,
  );

  static String _heightNumber(double value) =>
      value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}

/// The camera blends from the exact flat editor projection to an orthographic
/// three-quarter view. Its final scale uses the height slider's maximum, so
/// the floor and radar do not jump as the bed height changes.
class _HeightScene {
  _HeightScene(this.map, this.zone, double? radarHeight, this.phase)
    : radarHeight = radarHeight != null && radarHeight.isFinite
          ? radarHeight.clamp(0, 10)
          : null;

  final BedPlanProjection map;
  final BedZone zone;
  final double? radarHeight;
  final double phase;

  static const _floor = Color(0xFFFAFCFF);
  static const _grid = Color(0xFFD1DBF0);
  static const _axis = Color(0xFF8B9EC2);
  static const _outline = Color(0xFF3458C8);
  static const _margin = Color(0xFF526DE0);
  static const _yaw = .47;
  static final _cos = math.cos(_yaw);
  static final _sin = math.sin(_yaw);

  Offset _tilted(Offset point, double z) => Offset(
    _cos * point.dx - _sin * point.dy,
    (_sin * point.dx + _cos * point.dy) * .52 - z * .86,
  );

  Iterable<Offset> _corners(Rect rect) sync* {
    yield rect.topLeft;
    yield rect.topRight;
    yield rect.bottomRight;
    yield rect.bottomLeft;
  }

  late final Rect _envelope = _corners(map.world)
      .map((p) => _tilted(p, 0))
      .followedBy(
        _corners(map.world).map((p) => _tilted(p, BedZone.maxBedHeight)),
      )
      .followedBy([
        if (radarHeight case final height?) _tilted(Offset.zero, height),
      ])
      .fold<Rect?>(null, (rect, p) {
        final point = Rect.fromPoints(p, p);
        return rect?.expandToInclude(point) ?? point;
      })!;

  late final _plot = map.plot.deflate(12);
  late final _scale = math.min(
    _plot.width / _envelope.width,
    _plot.height / _envelope.height,
  );

  Offset _point(Offset point, [double z = 0]) {
    final flat = map.point(point.dx, point.dy);
    final tilted =
        _plot.center + (_tilted(point, z) - _envelope.center) * _scale;
    return Offset.lerp(flat, tilted, phase)!;
  }

  Path _polygon(Iterable<Offset> points) {
    final path = Path();
    var first = true;
    for (final p in points) {
      if (first) {
        path.moveTo(p.dx, p.dy);
        first = false;
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    return path..close();
  }

  void _surface(
    Canvas canvas,
    Iterable<Offset> points,
    Color color, {
    Color? border,
  }) {
    final path = _polygon(points);
    canvas.drawPath(path, Paint()..color = color);
    if (border != null) {
      canvas.drawPath(
        path,
        Paint()
          ..color = border
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  Iterable<Offset> _projectRect(Rect r, [double z = 0]) =>
      _corners(r).map((p) => _point(p, z));

  void _dashes(Canvas canvas, Path path, Color color) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (final metric in path.computeMetrics()) {
      for (double i = 0; i < metric.length; i += 8) {
        canvas.drawPath(
          metric.extractPath(i, math.min(i + 4.5, metric.length)),
          paint,
        );
      }
    }
  }

  void paint(Canvas canvas, void Function(Canvas, Offset) drawRadar) {
    final world = map.world;
    canvas.save();
    canvas.clipRect(map.plot.inflate(9));
    _surface(canvas, _projectRect(world), _floor, border: _axis);
    final floor = _polygon(_projectRect(world));
    canvas.save();
    canvas.clipPath(floor);
    for (var x = world.left.ceil(); x <= world.right.floor(); x++) {
      canvas.drawLine(
        _point(Offset(x.toDouble(), world.top)),
        _point(Offset(x.toDouble(), world.bottom)),
        Paint()..color = x == 0 ? _axis : _grid,
      );
    }
    for (var y = world.top.ceil(); y <= world.bottom.floor(); y++) {
      canvas.drawLine(
        _point(Offset(world.left, y.toDouble())),
        _point(Offset(world.right, y.toDouble())),
        Paint()..color = y == 0 ? _axis : _grid,
      );
    }
    if (zone.margin > 0) {
      final band = _polygon(_projectRect(zone.bounds.inflate(zone.margin)));
      canvas.drawPath(band, Paint()..color = const Color(0x22526DE0));
      _dashes(canvas, band, _margin);
    }
    _surface(
      canvas,
      _projectRect(zone.bounds.inflate(.025)),
      const Color(0x24435687),
    );
    canvas.restore();

    final bed = zone.bounds;
    final z = zone.bedHeight;
    final ground = _projectRect(bed).toList();
    final top = _projectRect(bed, z).toList();
    if (z > 0) {
      _surface(
        canvas,
        [top[1], top[2], ground[2], ground[1]],
        const Color(0xFF6181CE),
        border: _outline,
      );
      _surface(
        canvas,
        [top[2], top[3], ground[3], ground[2]],
        const Color(0xFF91AAEA),
        border: _outline,
      );
    }
    _surface(canvas, top, const Color(0xFFBFD1FF), border: _outline);
    final pillow = Rect.fromLTWH(
      bed.left + bed.width * .12,
      bed.top + bed.height * .1,
      bed.width * .76,
      bed.height * .23,
    );
    _surface(canvas, _projectRect(pillow, z), const Color(0xFFFFFFFF));
    final quilt = Rect.fromLTWH(
      bed.left + bed.width * .08,
      bed.top + bed.height * .4,
      bed.width * .84,
      bed.height * .52,
    );
    _surface(canvas, _projectRect(quilt, z), const Color(0xFF9AB4F2));

    final base = _point(Offset.zero);
    if (radarHeight case final ceiling?) {
      final radar = _point(Offset.zero, ceiling);
      if (ceiling > 0) {
        _dashes(
          canvas,
          Path()
            ..moveTo(base.dx, base.dy)
            ..lineTo(radar.dx, radar.dy),
          _outline,
        );
        canvas.drawCircle(base, 3, Paint()..color = const Color(0xFFFDFEFF));
        canvas.drawCircle(
          base,
          3,
          Paint()
            ..color = _outline
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
      drawRadar(canvas, radar);
    } else {
      drawRadar(canvas, base);
    }
    canvas.restore();
  }
}
