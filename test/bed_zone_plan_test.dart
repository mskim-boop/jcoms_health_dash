import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

// The test uses the same Material widgets as the production dialog.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/models/bed.dart';
import 'package:rhc_monitor/models/monitor_settings.dart';
import 'package:rhc_monitor/services/hub_client.dart';
import 'package:rhc_monitor/state/dashboard_controller.dart';
import 'package:rhc_monitor/widgets/bed_zone_plan.dart';
import 'package:rhc_monitor/widgets/registration_dialog.dart';

const _serial = 'HRS-2026-0001';
const _profile = <String, double>{
  'height': 2.4,
  'left': -.6,
  'right': .6,
  'front': -1,
  'back': 1,
  'margin': .2,
  'bed_height': .55,
};

final _plan = find.byKey(const ValueKey('bed-zone-plan'));

void main() {
  testWidgets('3D and 2D settle even if the window misses animation ticks', (
    tester,
  ) async {
    final preview = ValueNotifier(false);
    addTearDown(preview.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 640,
            height: 480,
            child: TickerMode(
              enabled: false,
              child: ValueListenableBuilder<bool>(
                valueListenable: preview,
                builder: (context, value, child) => BedZonePlan(
                  key: const ValueKey('bed-zone-plan'),
                  zone: BedZone.defaults,
                  onChanged: null,
                  showHeight: value,
                  radarHeight: 2.9,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(_planPainter(tester).perspective, 0);
    preview.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(_planPainter(tester).perspective, 1);
    preview.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(_planPainter(tester).perspective, 0);
  });

  testWidgets('an inactive window paints the selected view on the next frame', (
    tester,
  ) async {
    final previous = tester.binding.lifecycleState ?? AppLifecycleState.resumed;
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(previous));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final controller = _FakeController(
      installation: const ModuleInstallation(heightCm: 250),
    );
    await _open(tester, controller, size: const Size(1920, 1040));
    await _tap(tester, '배경 학습');
    final slider = find.byKey(const ValueKey('bed-height-slider'));
    final hold = await tester.startGesture(tester.getCenter(slider));
    await tester.pump(const Duration(milliseconds: 120));
    expect(_planPainter(tester).perspective, 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(_planPainter(tester).perspective, 1);
    await hold.up();
    await tester.pump();
    expect(_planPainter(tester).perspective, 0);
  });

  testWidgets(
    'quick track clicks and discrete input pulse 3D, then return to 2D',
    (tester) async {
      final controller = _FakeController(
        installation: const ModuleInstallation(heightCm: 250),
      );
      await _open(tester, controller, size: const Size(1920, 1040));
      await _tap(tester, '배경 학습');
      final height = find.byKey(const ValueKey('bed-height-slider'));
      final old = _zone(tester).bedHeight;

      // Press and release without allowing a paint in between, as with a short
      // Windows track click.
      await tester.tapAt(tester.getCenter(height) + const Offset(65, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(_zone(tester).bedHeight, isNot(old));
      expect(_planPainter(tester).perspective, greaterThan(.5));
      expect(
        find.byKey(const ValueKey('bed-zone-height-legend')),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(_planPainter(tester).perspective, 0);

      // A value notification without a held pointer still previews the height.
      tester.widget<Slider>(height).onChanged!(.7);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect(_zone(tester).bedHeight, .7);
      expect(_planPainter(tester).perspective, greaterThan(.5));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(_planPainter(tester).perspective, 0);
    },
  );

  testWidgets(
    'height slider holds a 3D preview then restores the same 2D plan',
    (tester) async {
      final controller = _FakeController(
        installation: const ModuleInstallation(heightCm: 250),
      );
      await _open(tester, controller, size: const Size(1920, 1040));
      await _tap(tester, '배경 학습');
      final before = _painted(tester);
      expect(_planPainter(tester).perspective, 0);

      final slider = find.byKey(const ValueKey('bed-height-slider'));
      final gesture = await tester.startGesture(
        tester.getCenter(slider),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        _planPainter(tester).perspective,
        allOf(greaterThan(0), lessThan(1)),
      );
      expect(
        find.byKey(const ValueKey('bed-zone-height-legend')),
        findsOneWidget,
      );
      final atHold = _zone(tester).bedHeight;

      await gesture.moveBy(const Offset(55, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_planPainter(tester).perspective, 1);
      expect(_zone(tester).bedHeight, greaterThan(atHold));
      expect(_planPainter(tester).radarHeight, 2.5);
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(_planPainter(tester).perspective, 0);
      expect(
        find.byKey(const ValueKey('bed-zone-height-legend')),
        findsNothing,
      );
      final flat = _painted(tester);
      expect(flat.origin, before.origin);
      expect(flat.bed, before.bed);
      expect(flat.radar, before.radar);
      expect(flat.scale, before.scale);

      final priorHeight = _zone(tester).bedHeight;
      tester.widget<Slider>(slider).focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 320));
      expect(_planPainter(tester).perspective, 1);
      expect(_zone(tester).bedHeight, lessThan(priorHeight));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(_planPainter(tester).perspective, 0);
      expect(_painted(tester).bed, before.bed);

      await tester.dragFrom(
        flat.origin + flat.bed.center,
        Offset(.4 * flat.scale, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(_zone(tester).bounds.center.dx, closeTo(.4, 1e-9));
      expect(_painted(tester).radar, before.radar);
    },
  );

  testWidgets('reduced motion toggles 3D without a transition', (tester) async {
    final controller = _FakeController(
      installation: const ModuleInstallation(heightCm: 250),
    );
    await _open(tester, controller, reduceMotion: true);
    await _tap(tester, '배경 학습');
    final slider = find.byKey(const ValueKey('bed-height-slider'));
    final hold = await tester.startGesture(
      tester.getCenter(slider),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 120));
    expect(_planPainter(tester).perspective, 1);
    await hold.up();
    await tester.pump();
    expect(_planPainter(tester).perspective, 0);
  });

  testWidgets(
    'preset load is draft-only and save, overwrite and delete use local settings',
    (tester) async {
      final preset = LayoutPreset(
        name: '표준 1인실',
        heightCm: 290,
        zone: {
          'left': -.2,
          'right': .6,
          'front': -1.5,
          'back': .5,
          'margin': .8,
          'bed_height': .45,
        },
      );
      final controller = _FakeController(
        installation: const ModuleInstallation(heightCm: 250),
        presets: [preset],
      );
      await _open(tester, controller);
      await _tap(tester, '배경 학습');
      await _tap(tester, '프리셋');
      expect(find.text('천장 2.9 m · 침대 0.8 × 2 m'), findsOneWidget);
      await _tap(tester, '불러오기');
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField))
            .controller!
            .text,
        '290',
      );
      expect(_zone(tester).toGeometry(), preset.zone);
      expect(controller.installationWrites, isEmpty);
      expect(controller.geometry, isNull);
      expect(controller.presetWrites, 0);

      tester
          .widget<Slider>(find.byKey(const ValueKey('bed-height-slider')))
          .onChanged!(.75);
      await tester.pumpAndSettle();
      await _tap(tester, '프리셋');
      await _tap(tester, '현재 배치 저장');
      await _tap(tester, '저장');
      expect(find.text('프리셋 이름을 1~30자로 입력해 주세요.'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, '프리셋 이름'),
        '새 대형 침상',
      );
      await _tap(tester, '저장');
      expect(controller.layoutPresets.last.name, '새 대형 침상');
      expect(controller.layoutPresets.last.heightCm, 290);
      expect(controller.layoutPresets.last.zone['bed_height'], .75);

      await _tap(tester, '현재 배치 저장');
      await tester.enterText(
        find.widgetWithText(TextField, '프리셋 이름'),
        preset.name,
      );
      await _tap(tester, '저장');
      final overwrite = find.ancestor(
        of: find.text('프리셋 덮어쓰기'),
        matching: find.byType(AlertDialog),
      );
      await tester.tap(
        find.descendant(of: overwrite, matching: find.text('취소')),
      );
      await tester.pumpAndSettle();
      expect(controller.presetWrites, 1);
      await _tap(tester, '저장');
      await _tap(tester, '덮어쓰기');
      expect(controller.layoutPresets.length, 2);
      expect(controller.layoutPresets.last.zone['bed_height'], .75);

      for (final name in ['새 대형 침상', preset.name]) {
        await tester.tap(find.byTooltip('$name 삭제'));
        await tester.pumpAndSettle();
        expect(find.text('프리셋 삭제'), findsOneWidget);
        await _tap(tester, '삭제');
      }
      expect(controller.layoutPresets, isEmpty);
      expect(find.text('저장된 프리셋이 없습니다.'), findsOneWidget);
      expect(controller.installationWrites, isEmpty);
      expect(controller.geometry, isNull);

      controller.presetError = StateError('프리셋 저장 오류 테스트');
      await _tap(tester, '현재 배치 저장');
      await tester.enterText(find.widgetWithText(TextField, '프리셋 이름'), '실패 확인');
      await _tap(tester, '저장');
      expect(find.text('프리셋 저장 오류 테스트'), findsOneWidget);
      expect(controller.layoutPresets, isEmpty);
    },
  );

  testWidgets(
    'fitted map keeps the radar fixed during and after a drag or resize',
    (tester) async {
      final controller = _FakeController(
        installation: const ModuleInstallation(heightCm: 290),
        profile: {..._profile, 'left': -.4, 'right': .4, 'margin': .8},
      );
      await _open(tester, controller, size: const Size(1920, 1040));
      await _tap(tester, '배경 학습');
      final before = _painted(tester);
      final centre = before.origin + before.bed.center;
      final radar = before.origin + before.radar;
      final delta = const Offset(1.05, -.65) * before.scale;
      final pointer = await tester.startGesture(
        centre,
        kind: PointerDeviceKind.mouse,
      );
      await pointer.moveBy(delta);
      await tester.pump();
      final during = _painted(tester);
      expect(during.origin + during.radar, radar);
      expect(
        ((during.origin + during.bed.center) - centre - delta).distance,
        lessThan(1e-6),
      );

      await pointer.up();
      await tester.pumpAndSettle();
      final after = _painted(tester);
      expect(after.origin + after.radar, radar);
      expect(after.bed.center, during.bed.center);
      expect(after.scale, before.scale);
      // The margin crosses the top edge. This used to re-centre the view on release.
      expect(after.margin.top, lessThan(before.plot.top));
      _expectBounds(tester, const Rect.fromLTRB(.65, -1.65, 1.45, .35));

      await tester.dragFrom(
        after.origin + after.bed.bottomRight,
        const Offset(.2, .25) * after.scale,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final resized = _painted(tester);
      expect(resized.origin + resized.radar, radar);
      expect(resized.bed.topLeft, after.bed.topLeft);
      _expectBounds(tester, const Rect.fromLTRB(.65, -1.65, 1.65, .6));

      await _tap(tester, '침대 맞춤');
      final refitted = _painted(tester);
      expect(refitted.radar, isNot(after.radar));
      expect(refitted.plot.deflate(14).contains(refitted.radar), isTrue);
      expect(controller.geometry, isNull);
    },
  );

  test('fitting a distant bed includes the radar and the margin', () {
    final zone = BedZone.fromGeometry({
      'left': 2,
      'right': 3,
      'front': -3,
      'back': -2,
      'margin': .15,
    });
    final camera = BedPlanProjection(
      const Size(690, 488),
      zone,
      overview: false,
    );
    expect(camera.plot.deflate(14).contains(camera.point(0, 0)), isTrue);
    final band = camera.rect(zone.bounds.inflate(zone.margin));
    expect(camera.plot.contains(band.topLeft), isTrue);
    expect(camera.plot.contains(band.bottomRight), isTrue);
  });

  testWidgets('desktop fit enlarges the bed and corner hit targets', (
    tester,
  ) async {
    final controller = _FakeController(
      installation: const ModuleInstallation(heightCm: 290),
      profile: {..._profile, 'left': -.4, 'right': .4, 'margin': .8},
    );
    await _open(tester, controller, size: const Size(1920, 1040));
    await _tap(tester, '배경 학습');
    final initial = _zone(tester);
    final size = tester.getSize(_plan);
    final fit = BedPlanProjection(size, initial, overview: false);
    final full = BedPlanProjection(size, initial, overview: true);
    expect(size.height, greaterThanOrEqualTo(475));
    expect(fit.rect(initial.bounds).width, greaterThan(70));
    expect(fit.pixelsPerMetre, greaterThan(full.pixelsPerMetre * 1.5));
    expect(tester.widget<BedZonePlan>(_plan).overview, isFalse);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    final origin = tester.getTopLeft(_plan);
    final corner = origin + fit.rect(initial.bounds).bottomRight;
    final mouseRegion = find.descendant(
      of: _plan,
      matching: find.byType(MouseRegion),
    );
    await mouse.addPointer(location: origin - const Offset(1, 1));
    await mouse.moveTo(origin + fit.rect(initial.bounds).center);
    await tester.pump();
    expect(
      tester.widget<MouseRegion>(mouseRegion).cursor,
      SystemMouseCursors.grab,
    );
    await mouse.moveTo(corner + const Offset(10, 10));
    await tester.pump();
    expect(
      tester.widget<MouseRegion>(mouseRegion).cursor,
      SystemMouseCursors.resizeUpLeftDownRight,
    );
    await mouse.removePointer();

    // Pointer is 10 px outside the bed and the 14 px visible handle, but
    // inside the 28 px hit target. Both corner coordinates must resize.
    await tester.dragFrom(
      corner + const Offset(10, 10),
      const Offset(.35, .3) * fit.pixelsPerMetre,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    _expectBounds(tester, const Rect.fromLTRB(-.4, -1, .75, 1.3));
    final resized = _zone(tester).toGeometry();

    await _tap(tester, '전체 범위');
    expect(tester.widget<BedZonePlan>(_plan).overview, isTrue);
    await _tap(tester, '침대 맞춤');
    expect(tester.widget<BedZonePlan>(_plan).overview, isFalse);
    expect(_zone(tester).toGeometry(), resized);
    expect(controller.geometry, isNull);
  });

  testWidgets('drag, resize, nudge and reset the zone before learning', (
    tester,
  ) async {
    final controller = _FakeController(
      installation: const ModuleInstallation(heightCm: 250),
    );
    await _open(tester, controller);
    await _tap(tester, '배경 학습');
    await _tap(tester, '전체 범위');
    expect(_zone(tester).toGeometry(), containsPair('front', -1.0));
    expect(find.byType(TextFormField), findsOneWidget);
    final origin = tester.getCenter(_plan);
    final scale = _scale(tester);
    await tester.dragFrom(
      origin,
      Offset(.9, -.5) * scale,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    _expectBounds(tester, const Rect.fromLTRB(.3, -1.5, 1.5, .5));
    expect(controller.geometry, isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    _expectBounds(tester, const Rect.fromLTRB(.35, -1.5, 1.55, .5));
    await _tap(tester, '기본값으로');
    _expectBounds(tester, const Rect.fromLTRB(-.6, -1, .6, 1));

    // Pull the foot-side corner outward, then push it inward to the minimum.
    await tester.dragFrom(
      origin + Offset(.6, 1) * scale,
      Offset(8, 8) * scale,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    _expectBounds(tester, const Rect.fromLTRB(-.6, -1, 3, 3));
    await tester.dragFrom(
      origin + Offset(3, 3) * scale,
      Offset(-7, -7) * scale,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    _expectBounds(tester, const Rect.fromLTRB(-.6, -1, -.1, 0));

    // Draft and sliders survive tab navigation, with no hub call before confirm.
    expect(find.byType(Slider), findsNWidgets(2));
    final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
    expect(sliders.last.max, 1.2);
    expect(sliders.last.divisions, 24);
    sliders.last.onChanged!(.7);
    sliders.first.onChanged!(.4);
    await tester.pumpAndSettle();
    await _tap(tester, '사용자 설정');
    await _tap(tester, '배경 학습');
    _expectBounds(tester, const Rect.fromLTRB(-.6, -1, -.1, 0));

    await _tap(tester, '빈방 학습 시작');
    await _tap(tester, '취소');
    expect(controller.geometry, isNull);
    await _tap(tester, '빈방 학습 시작');
    await _tap(tester, '학습 시작');

    final geometry = controller.geometry!;
    expect(geometry.keys, unorderedEquals(_profile.keys));
    expect(geometry['height'], 2.5);
    expect(geometry['left'], -.6);
    expect(geometry['right'], closeTo(-.1, 1e-9));
    expect(geometry['front'], -1);
    expect(geometry['back'], 0);
    expect(geometry['margin'], .4);
    expect(geometry['bed_height'], .7);
    expect(tester.widget<BedZonePlan>(_plan).onChanged, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'only a changed ceiling installation writes preserved legacy values',
    (tester) async {
      final controller = _FakeController(
        installation: const ModuleInstallation(
          heightCm: 250,
          tiltDeg: -12,
          distanceCm: 135,
          installer: '기존 설치자',
          position: '기존 위치',
          note: '기존 메모',
        ),
      );
      await _open(tester, controller);
      await _tap(tester, '배경 학습');
      for (final label in [
        '설치 방식',
        '기울기',
        '침대와 거리',
        '설치 메모',
        '설치자',
        '설치 위치 설명',
      ]) {
        expect(find.text(label), findsNothing);
      }
      await _tap(tester, '설치 저장');
      expect(
        controller.installationWrites,
        isEmpty,
        reason: '기존 mount=null은 새 기록을 만들지 않아야 합니다.',
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, '예: 250'),
        '270',
      );
      await _tap(tester, '설치 저장');
      final values = controller.installationWrites.single;
      expect(values.mount, 'ceiling');
      expect(values.heightCm, 270);
      expect(values.tiltDeg, -12);
      expect(values.distanceCm, 135);
      expect(values.position, '기존 위치');
      expect(values.installer, '기존 설치자');
      expect(values.note, '기존 메모');
    },
  );

  testWidgets('desktop fits the two-tab installation and learning workflow', (
    tester,
  ) async {
    final controller = _FakeController(
      installation: const ModuleInstallation(
        heightCm: 250,
        installedAt: '2026-05-15T12:34:56',
      ),
      wifi: const ModuleWifi(
        serial: _serial,
        online: true,
        ssid: 'Ward Staff',
        rssi: -80,
        wantedState: 'failed',
        wantedDetail: 'reverted',
      ),
    );
    await _open(tester, controller, size: const Size(1920, 1040));
    await _tap(tester, '배경 학습');
    expect(find.text('Ward Staff'), findsOneWidget);
    expect(find.text('-80 dBm · 약함'), findsOneWidget);
    expect(find.text('실패'), findsOneWidget);
    expect(find.text('Wi-Fi 설정').hitTestable(), findsOneWidget);
    expect(find.byType(Tab), findsNWidgets(2));
    expect(find.text('설치 설정'), findsNothing);
    expect(find.textContaining('배경 학습 열기'), findsNothing);
    expect(find.text('설치 높이 변경'), findsNothing);
    expect(find.text('수신 중'), findsOneWidget);
    expect(find.textContaining('2026-05-15 12:34:56'), findsOneWidget);

    final module = tester.getCenter(find.text('모듈 연결'));
    final ceiling = tester.getCenter(find.text('천장 설치'));
    final placement = tester.getCenter(find.text('침대 배치'));
    final learning = tester.getCenter(find.text('빈방 학습'));
    expect(module.dy, lessThan(ceiling.dy));
    expect(ceiling.dx, lessThan(placement.dx));
    expect(placement.dx, lessThan(learning.dx));
    final scroll = tester.widget<Scrollbar>(find.byType(Scrollbar));
    expect(scroll.controller!.position.maxScrollExtent, 0);
  });

  testWidgets('the compact workflow can scroll to placement and learning', (
    tester,
  ) async {
    final controller = _FakeController(
      installation: const ModuleInstallation(heightCm: 250),
    );
    await _open(tester, controller, size: const Size(1024, 720));
    await _tap(tester, '배경 학습');
    final scroll = tester.widget<Scrollbar>(find.byType(Scrollbar));
    expect(scroll.controller!.position.maxScrollExtent, greaterThan(0));
    await tester.ensureVisible(find.text('빈방 학습'));
    await tester.pumpAndSettle();
    expect(find.text('빈방 학습').hitTestable(), findsOneWidget);
    expect(find.text('빈방 학습 시작').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changed installation blocks learning until Ctrl+Enter saves', (
    tester,
  ) async {
    final controller = _FakeController(
      installation: const ModuleInstallation(heightCm: 250),
    );
    await _open(tester, controller, size: const Size(1920, 1040));
    await _tap(tester, '배경 학습');
    final start = find.widgetWithText(FilledButton, '빈방 학습 시작');
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
    await tester.enterText(find.byType(TextFormField), '270');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    expect(find.text('설치 정보를 먼저 저장해 주세요.'), findsWidgets);

    await _tap(tester, '$_serial (현재)');
    await _tap(tester, 'HRS-2026-0002 · 수신 중 / 미설치');
    expect(controller.geometry, isNull);
    expect(controller.installationSerials, isEmpty);
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    final draft = _zone(tester).withBedHeight(.65);
    tester
        .widget<Slider>(find.byKey(const ValueKey('bed-height-slider')))
        .onChanged!(draft.bedHeight);
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(controller.installationSerials, ['HRS-2026-0002']);
    expect(controller.installationWrites.single.heightCm, 270);
    expect(_zone(tester).toGeometry(), draft.toGeometry());
    expect(find.text('설치 정보를 저장했습니다.'), findsOneWidget);
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);

    await _tap(tester, '빈방 학습 시작');
    await _tap(tester, '학습 시작');
    expect(controller.geometry, {'height': 2.7, ...draft.toGeometry()});
    expect(tester.widget<BedZonePlan>(_plan).onChanged, isNull);
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '설치 저장'))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '닫기'))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '모듈 설치 해제'))
          .onPressed,
      isNull,
    );
    await _tap(tester, '사용자 설정');
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '환자 정보 저장'))
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('uninstall confirms and manual offline modules cannot learn', (
    tester,
  ) async {
    final controller = _FakeController(
      installation: const ModuleInstallation(heightCm: 250),
    );
    await _open(tester, controller, size: const Size(1920, 1040));
    await _tap(tester, '배경 학습');
    await _tap(tester, '모듈 설치 해제');
    await _tap(tester, '취소');
    expect(controller.installationSerials, isEmpty);
    await _tap(tester, '모듈 설치 해제');
    await _tap(tester, '설치 해제');
    expect(controller.assignedSerial, isNull);
    expect(controller.installationSerials, ['']);

    final start = find.widgetWithText(FilledButton, '빈방 학습 시작');
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    expect(find.text('모듈을 설치하고 저장한 뒤 학습할 수 있습니다.'), findsWidgets);
    await _tap(tester, '설치 안 함');
    await _tap(tester, '직접 입력…');
    await _tap(tester, '설치 저장');
    expect(find.text('HRS-2026-0001 형식으로 입력해 주세요.'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'HRS-2026-0001'),
      'HRS-2026-0003',
    );
    await _tap(tester, '설치 저장');
    expect(controller.installationSerials, ['', 'HRS-2026-0003']);
    expect(find.text('연결 안 됨'), findsOneWidget);
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    controller.onlineSerials.add('HRS-2026-0003');
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
    expect(controller.geometry, isNull);
  });

  testWidgets('learning falls back to the current profile radar height', (
    tester,
  ) async {
    final controller = _FakeController(
      installation: const ModuleInstallation(),
    );
    await _open(tester, controller);
    await _tap(tester, '배경 학습');
    await _tap(tester, '빈방 학습 시작');
    await _tap(tester, '학습 시작');
    expect(controller.geometry, _profile);
    await tester.pumpWidget(const SizedBox());
  });
}

({Offset origin, Offset radar, Rect bed, Rect margin, Rect plot, double scale})
_painted(WidgetTester tester) {
  final canvas = find.descendant(
    of: _plan,
    matching: find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is BedZonePlanPainter,
    ),
  );
  final painter =
      tester.widget<CustomPaint>(canvas).painter! as BedZonePlanPainter;
  return (
    origin: tester.getTopLeft(canvas),
    radar: painter.map.point(0, 0),
    bed: painter.map.rect(painter.zone.bounds),
    margin: painter.map.rect(painter.zone.bounds.inflate(painter.zone.margin)),
    plot: painter.map.plot,
    scale: painter.map.pixelsPerMetre,
  );
}

BedZonePlanPainter _planPainter(WidgetTester tester) {
  final canvas = find.descendant(
    of: _plan,
    matching: find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is BedZonePlanPainter,
    ),
  );
  return tester.widget<CustomPaint>(canvas).painter! as BedZonePlanPainter;
}

double _scale(WidgetTester tester) {
  final size = tester.getSize(_plan);
  return math.min(size.width - 98, size.height - 48) / (2 * 3.2);
}

BedZone _zone(WidgetTester tester) => tester.widget<BedZonePlan>(_plan).zone;

void _expectBounds(WidgetTester tester, Rect expected) {
  final actual = _zone(tester).bounds;
  expect(actual.left, closeTo(expected.left, 1e-9));
  expect(actual.right, closeTo(expected.right, 1e-9));
  expect(actual.top, closeTo(expected.top, 1e-9));
  expect(actual.bottom, closeTo(expected.bottom, 1e-9));
}

Future<void> _open(
  WidgetTester tester,
  _FakeController controller, {
  Size size = const Size(1280, 800),
  bool reduceMotion = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      builder: reduceMotion
          ? (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            )
          : null,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (context) => BedSettingsDialog(
                bed: Bed.empty('302', 1),
                controller: controller,
              ),
            ),
            child: const Text('열기'),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, '열기');
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  if (target.evaluate().length == 1) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }
  await tester.tap(target);
  await tester.pumpAndSettle();
}

class _FakeController extends DashboardController {
  _FakeController({
    required this.installation,
    this.profile = _profile,
    this.wifi,
    List<LayoutPreset> presets = const [],
  }) : _presets = [...presets];

  final List<LayoutPreset> _presets;
  int presetWrites = 0;
  StateError? presetError;

  @override
  List<LayoutPreset> get layoutPresets => List.unmodifiable(_presets);

  @override
  Future<void> saveLayoutPreset(LayoutPreset preset) async {
    if (presetError case final error?) throw error;
    presetWrites++;
    _presets.removeWhere((old) => old.name == preset.name);
    _presets.add(preset);
    notifyListeners();
  }

  @override
  Future<void> deleteLayoutPreset(String name) async {
    if (presetError case final error?) throw error;
    _presets.removeWhere((p) => p.name == name);
    notifyListeners();
  }

  final Map<String, double> profile;
  final ModuleWifi? wifi;

  @override
  Future<ModuleWifi> moduleWifi(String serial) async =>
      wifi ?? ModuleWifi(serial: serial);

  ModuleInstallation? installation;
  String? assignedSerial = _serial;
  final onlineSerials = <String>{_serial, 'HRS-2026-0002'};
  final installationSerials = <String>[];
  Map<String, double>? geometry;
  LearnStatus? job;
  final installationWrites = <ModuleInstallation>[];

  @override
  bool get isLive => true;

  @override
  String? moduleSerial(String bedLabel) =>
      bedLabel == '302-1' ? assignedSerial : null;

  @override
  ModuleInstallation? moduleInstallation(String bedLabel) =>
      bedLabel == '302-1' ? installation : null;

  @override
  List<HubModule> get modules => [
    for (final serial in {
      _serial,
      'HRS-2026-0002',
      ...[?assignedSerial],
    })
      HubModule(
        serial: serial,
        label: serial == assignedSerial ? '302-1' : null,
        online: onlineSerials.contains(serial),
        installation: serial == assignedSerial ? installation : null,
      ),
  ];

  @override
  Future<({LearnStatus? job, Map<String, double>? geometry})> learnStatus(
    String serial,
  ) async => (job: job, geometry: profile);

  @override
  Future<LearnStatus> startLearn(
    String serial,
    Map<String, double> geometry,
  ) async {
    expect(serial, assignedSerial);
    expect(onlineSerials.contains(serial), isTrue);
    this.geometry = geometry;
    return job = const LearnStatus(
      state: 'preparing',
      message: '감지 구역에서 나가세요 · 8초',
      running: true,
    );
  }

  @override
  Future<void> assignModule(
    Bed bed,
    String serial, [
    ModuleInstallation? values,
  ]) async {
    installationSerials.add(serial);
    if (values != null) installationWrites.add(values);
    assignedSerial = serial.isEmpty ? null : serial;
    installation = values;
    notifyListeners();
  }
}
