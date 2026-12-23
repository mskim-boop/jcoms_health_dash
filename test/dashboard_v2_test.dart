import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageByteFormat, PointerDeviceKind, SemanticsAction;

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhc_monitor/main.dart';
import 'package:rhc_monitor/models/bed.dart';
import 'package:rhc_monitor/models/heart_correction.dart';
import 'package:rhc_monitor/models/monitor_settings.dart';
import 'package:rhc_monitor/models/vital_level.dart';
import 'package:rhc_monitor/logic/alert_statistics.dart';
import 'package:rhc_monitor/models/vital_row.dart';
import 'package:rhc_monitor/services/assignment_store.dart';
import 'package:rhc_monitor/services/patient_repository.dart';
import 'package:rhc_monitor/services/vital_data_service.dart';
import 'package:rhc_monitor/state/dashboard_controller.dart';
import 'package:rhc_monitor/theme/app_theme.dart';
import 'package:rhc_monitor/widgets/alert_presentation.dart';
import 'package:rhc_monitor/widgets/alert_history.dart';
import 'package:rhc_monitor/widgets/dashboard_bed.dart';
import 'package:rhc_monitor/widgets/dashboard_filters.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (_heartCaptureDir != null) {
    setUpAll(() async {
      final loader = FontLoader('NotoSansKR');
      for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
        loader.addFont(
          rootBundle.load('assets/fonts/NotoSansCJKkr-$weight.otf'),
        );
      }
      await loader.load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    });
  }

  testWidgets(
    'heart correction saves, updates cards and displays original log values',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 768);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _MemoryStore();
      final controller = DashboardController(
        patientRepository: _PatientFixture(),
        vitalDataService: _HeartVitals(),
        assignmentStore: store,
      );
      await tester.pumpWidget(
        RepaintBoundary(
          key: _heartCaptureKey,
          child: RhcMonitorApp(createController: () => controller),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, _filter('전체회전'));
      await _tap(tester, _filter('2층'));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(_cardText('201-3', '55'), findsOneWidget);
      expect(_cardText('201-3', '심박 위험'), findsOneWidget);
      expect(find.text('보정'), findsNothing);

      await _tap(tester, find.text('전체 설정'));
      await _tap(tester, find.byKey(const ValueKey('settings-menu-alert')));
      await _tap(
        tester,
        find.byKey(const ValueKey('heart-correction-quarterSwing')),
      );
      expect(
        find.byKey(const ValueKey('settings-dirty-alert')),
        findsOneWidget,
      );
      expect(controller.settings.heartCorrection, HeartCorrection.raw);
      await tester.drag(find.byType(ListView).last, const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(
        find.text(
          '침대별 최근 10분 심박 중앙값에서 변동 폭을 선택한 비율만큼 반영합니다. 10분 기록이 없으면 원본값을 표시합니다.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('보정값 = 최근 10분 중앙값 + (현재 심박 − 중앙값) × 반영 비율'),
        findsOneWidget,
      );
      expect(find.text('예: 중앙값 80, 현재 90 → 82.5 BPM'), findsOneWidget);
      await _captureHeart(tester, 'hrm-settings');
      await _tap(tester, find.text('설정 저장'));
      expect(controller.settings.heartCorrection, HeartCorrection.quarterSwing);
      expect(
        (await store.loadSettings())!.heartCorrection,
        HeartCorrection.quarterSwing,
      );
      if (controller
              .vitalFor(
                controller.allBeds.firstWhere((b) => b.label == '201-3'),
              )!
              .heart !=
          55) {
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
      expect(_cardText('201-3', '73.8'), findsOneWidget);
      expect(_cardText('201-3', '정상'), findsOneWidget);
      expect(_cardText('201-3', '보정'), findsOneWidget);
      expect(_cardText('201-3', '18'), findsOneWidget);
      expect(
        controller.alertStatistics.events.where(
          (a) => a.metric == AlertMetric.heart && a.bed.label == '201-3',
        ),
        isEmpty,
      );
      await _captureHeart(tester, 'hrm-bed');

      await _tap(tester, _cardText('201-3', 'BPM'));
      expect(find.text('76.9 bpm'), findsWidgets);
      expect(find.text('(원본 55.0)'), findsOneWidget);
      expect(find.text('18.0 rpm'), findsWidgets);
      final raw = tester.widget<Text>(find.text('(원본 55.0)'));
      expect(raw.style!.color, AppColors.textSecondary);
      await tester.ensureVisible(find.text('(원본 55.0)'));
      await tester.pumpAndSettle();
      await _captureHeart(tester, 'hrm-log');
      await _tap(tester, find.byTooltip('닫기'));

      await _tap(tester, find.text('전체 설정'));
      await _tap(tester, find.byKey(const ValueKey('settings-menu-alert')));
      await _tap(tester, find.byKey(const ValueKey('heart-correction-raw')));
      await _tap(tester, find.text('설정 저장'));
      expect(controller.settings.heartCorrection, HeartCorrection.raw);
      if (controller
              .vitalFor(
                controller.allBeds.firstWhere((b) => b.label == '201-3'),
              )!
              .heart !=
          55) {
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
      expect(_cardText('201-3', '55'), findsOneWidget);
      expect(_cardText('201-3', '보정'), findsNothing);
      expect(
        controller.alertStatistics.events.where(
          (a) => a.metric == AlertMetric.heart,
        ),
        isNotEmpty,
      );
      await _tap(tester, _cardText('201-3', 'BPM'));
      expect(find.text('67.5 bpm'), findsWidgets);
      expect(find.text('(원본 55.0)'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('heart correction slider snaps, updates its preview and saves', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1366, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _MemoryStore();
    final controller = _controller(store);
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();

    Finder tick(HeartCorrection correction) =>
        find.byKey(ValueKey('heart-correction-${correction.name}'));
    final slider = find.byKey(const ValueKey('heart-correction-slider'));
    final dirty = find.byKey(const ValueKey('settings-dirty-alert'));
    Future<void> openAlert() async {
      await _tap(tester, find.text('전체 설정'));
      await _tap(tester, find.byKey(const ValueKey('settings-menu-alert')));
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
    }

    void expectCorrection(HeartCorrection correction, String example) {
      expect(tester.widget<Slider>(slider).value, correction.index.toDouble());
      expect(
        find.text(
          correction.corrected ? '${correction.percent} 반영' : '100% · 원본값 (기본)',
        ),
        findsOneWidget,
      );
      expect(find.text('예: 중앙값 80, 현재 90 → $example BPM'), findsOneWidget);
    }

    await openAlert();
    expectCorrection(HeartCorrection.raw, '90.0');
    expect(dirty, findsNothing);

    final rawX = tester.getCenter(tick(HeartCorrection.raw)).dx;
    final halfX = tester.getCenter(tick(HeartCorrection.halfSwing)).dx;
    await tester.dragFrom(
      Offset(rawX, tester.getCenter(slider).dy),
      Offset(halfX - rawX, 0),
    );
    await tester.pumpAndSettle();
    expectCorrection(HeartCorrection.halfSwing, '85.0');
    expect(dirty, findsOneWidget);
    expect(controller.settings.heartCorrection, HeartCorrection.raw);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expectCorrection(HeartCorrection.threeQuarterSwing, '87.5');
    await _tap(tester, tick(HeartCorrection.quarterSwing));
    expectCorrection(HeartCorrection.quarterSwing, '82.5');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expectCorrection(HeartCorrection.quarterSwing, '82.5');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expectCorrection(HeartCorrection.halfSwing, '85.0');

    await _tap(tester, tick(HeartCorrection.raw));
    expectCorrection(HeartCorrection.raw, '90.0');
    expect(dirty, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expectCorrection(HeartCorrection.raw, '90.0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expectCorrection(HeartCorrection.threeQuarterSwing, '87.5');
    await _tap(tester, find.text('설정 저장'));
    expect(
      controller.settings.heartCorrection,
      HeartCorrection.threeQuarterSwing,
    );
    expect(
      (await store.loadSettings())!.heartCorrection,
      HeartCorrection.threeQuarterSwing,
    );

    await openAlert();
    expectCorrection(HeartCorrection.threeQuarterSwing, '87.5');
    await _tap(tester, tick(HeartCorrection.raw));
    expect(dirty, findsOneWidget);
    await _tap(tester, find.text('취소'));
    await _tap(tester, find.text('저장하지 않고 닫기'));
    expect(
      controller.settings.heartCorrection,
      HeartCorrection.threeQuarterSwing,
    );
    expect(
      (await store.loadSettings())!.heartCorrection,
      HeartCorrection.threeQuarterSwing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('old and new fall journal reasons retain the red severity', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final history = AlertStatistics.fromMeasurements([], (_) => []);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlertHistory(
            history: history,
            journal: [
              for (final (patient, reason) in [
                ('이전 기록', '낙상 위험 · 심박 주의 64 BPM'),
                ('새 기록', '낙상 의심'),
                ('주의 기록', '낙상 주의'),
                ('심박 기록', '심박 위험 55 BPM'),
              ])
                {
                  'bed': '201-1',
                  'patient': patient,
                  'reason': reason,
                  'action': '조치완료',
                  'time': '2026-12-21T00:00:00Z',
                },
            ],
          ),
        ),
      ),
    );
    await _tap(tester, find.text('조치 기록'));
    expect(find.text('낙상 위험 · 심박 주의 64 BPM'), findsNothing);
    expect(find.text('낙상 의심 · 심박 주의 64 BPM'), findsOneWidget);
    expect(find.text('낙상 의심'), findsOneWidget);
    expect(find.text('심박 위험 55 BPM'), findsOneWidget);
    expect(find.text('낙상 주의'), findsOneWidget);
    for (final (patient, condition) in [
      ('이전 기록', BedCondition.danger),
      ('새 기록', BedCondition.danger),
      ('주의 기록', BedCondition.caution),
      ('심박 기록', BedCondition.danger),
    ]) {
      final surface = tester.widget<AlertSeveritySurface>(
        find.ancestor(
          of: find.text('201-1호 · $patient'),
          matching: find.byType(AlertSeveritySurface),
        ),
      );
      expect(surface.condition, condition);
    }
  });

  testWidgets('알림 창과 심박·호흡 타일에서 해당 병상의 통계를 연다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = _controller(_MemoryStore());
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('JcomsCare'), findsOneWidget);
    expect(find.byIcon(Icons.schedule_outlined), findsOneWidget);
    for (final title in ['모니터링', '통계', '정보등록', '사용자', '센서 현황']) {
      expect(find.text(title), findsNothing);
    }
    expect(find.byTooltip('알림창 열기'), findsNothing);
    expect(find.text('알림'), findsOneWidget);
    await _tap(tester, find.text('알림'));
    final dialog = find.byType(Dialog);
    expect(dialog, findsOneWidget);
    final panel = find.byKey(const ValueKey('alerts-dialog-panel'));
    expect(tester.getCenter(panel).dx, 512);
    expect(tester.getTopLeft(panel).dy, 20);
    expect(find.byKey(const ValueKey('alert-pending-list')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('alert-measurement-history')),
      findsNothing,
    );
    expect(find.text('알림 이력'), findsOneWidget);
    await _tap(tester, find.text('알림 이력'));
    expect(
      find.descendant(of: dialog, matching: find.text('심박 55 BPM')),
      findsOneWidget,
    );
    await _tap(tester, find.byTooltip('닫기'));
    expect(dialog, findsNothing);
    expect(find.text('12뷰'), findsNothing);

    await _tap(tester, _cardText('201-1', '심박'));
    expect(find.text('201-1 · 베드 통계'), findsOneWidget);
    expect(find.text('201-1 · 호실 설정'), findsNothing);
    expect(find.text('평균 심박동 추이'), findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('73.0 bpm')),
      findsWidgets,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('55.0 bpm')),
      findsNothing,
    );
    await _tap(tester, find.byTooltip('닫기'));
    await _tap(tester, _cardText('201-3', '호흡'));
    expect(find.text('201-3 · 베드 통계'), findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('55.0 bpm')),
      findsWidgets,
    );
    await _tap(tester, find.byTooltip('닫기'));
    await _tap(tester, _cardText('201-2', 'BPM'));
    expect(find.text('201-2 · 베드 통계'), findsOneWidget);
    expect(find.text('선택한 기간에 기록된 측정값이 없습니다.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Alert history keeps period, severity, floor and 12-item pages', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 920));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      RhcMonitorApp(
        createController: () => DashboardController(
          patientRepository: _PatientFixture(),
          vitalDataService: _HistoryVitals(),
          assignmentStore: _MemoryStore(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('알림'));
    await _tap(tester, find.text('알림 이력'));

    final history = find.byKey(const ValueKey('alert-measurement-history'));
    Finder inHistory(String text) =>
        find.descendant(of: history, matching: find.text(text));
    Finder pageButton(String tooltip) =>
        find.descendant(of: history, matching: find.byTooltip(tooltip));
    expect(inHistory('총 14건'), findsOneWidget);
    expect(inHistory('1 / 2'), findsOneWidget);
    expect(inHistory('심박 52 BPM'), findsOneWidget);
    expect(inHistory('심박 67 BPM'), findsOneWidget);
    expect(
      find.descendant(of: history, matching: find.byType(AlertSeverityLabel)),
      findsNWidgets(12),
    );

    await _tap(tester, pageButton('다음 페이지'));
    expect(inHistory('2 / 2'), findsOneWidget);
    expect(inHistory('심박 62 BPM'), findsOneWidget);
    expect(inHistory('심박 52 BPM'), findsNothing);
    expect(inHistory('심박 67 BPM'), findsNothing);
    await _tap(tester, pageButton('이전 페이지'));
    expect(inHistory('1 / 2'), findsOneWidget);
    await _tap(tester, pageButton('다음 페이지'));

    await _tap(tester, inHistory('전체 단계'));
    await _tap(tester, find.text('주의').last);
    expect(inHistory('총 13건'), findsOneWidget);
    expect(inHistory('1 / 2'), findsOneWidget);
    expect(inHistory('심박 67 BPM'), findsOneWidget);
    expect(inHistory('심박 52 BPM'), findsNothing);

    await _tap(tester, inHistory('주의').first);
    await _tap(tester, find.text('위험').last);
    expect(inHistory('총 1건'), findsOneWidget);
    expect(inHistory('심박 52 BPM'), findsOneWidget);
    await _tap(tester, inHistory('전체 층'));
    await _tap(tester, find.text('2층').last);
    expect(inHistory('총 0건'), findsOneWidget);
    await _tap(tester, inHistory('최근 기록일'));
    await _tap(tester, find.text('최근 7일').last);
    expect(inHistory('총 1건'), findsOneWidget);
    expect(inHistory('심박 51 BPM'), findsOneWidget);

    await _tap(tester, find.text('처리할 알림 2'));
    expect(history, findsNothing);
    expect(find.text('처리할 알림 2'), findsOneWidget);
    await _tap(tester, find.text('알림 이력'));
    expect(inHistory('최근 7일'), findsOneWidget);
    expect(inHistory('심박 51 BPM'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Header opens pending alerts and the same dialog shows actions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _MemoryStore();
    final controller = DashboardController(
      patientRepository: _PatientFixture(),
      vitalDataService: _ChangingVitals(),
      assignmentStore: store,
      clock: () => DateTime(2026, 11, 30, 8),
    );
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('201-3호 심박 위험!'));
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byKey(const ValueKey('alert-pending-list')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('alert-measurement-history')),
      findsNothing,
    );
    expect(find.text('처리할 알림 1'), findsOneWidget);
    expect(find.text('지속관찰'), findsNothing);
    await _tap(tester, find.text('추가 조치'));
    await _tap(tester, find.text('지속관찰'));
    expect(find.text('처리할 알림 1'), findsOneWidget);
    expect(store.entries.last['action'], '지속관찰');
    await _tap(tester, find.text('조치완료'));
    expect(find.text('처리할 알림 0'), findsOneWidget);
    expect(find.text('확인할 알림이 없습니다.'), findsOneWidget);

    await _tap(tester, find.text('알림 이력'));
    expect(find.text('기록 시각이 있는 측정 데이터가 없습니다.'), findsOneWidget);
    await _tap(tester, find.text('조치 기록'));
    final journal = find.byKey(const ValueKey('alert-action-history'));
    Finder inJournal(String text) =>
        find.descendant(of: journal, matching: find.text(text));
    expect(inJournal('조치완료'), findsOneWidget);
    expect(inJournal('지속관찰'), findsOneWidget);
    expect(inJournal('심박 위험 55 BPM'), findsWidgets);
    expect(inJournal('2026.11.30 08:00:00'), findsWidgets);
    final completionRow = find.ancestor(
      of: inJournal('조치완료'),
      matching: find.byType(AlertSeveritySurface),
    );
    expect(
      tester.widget<AlertSeveritySurface>(completionRow).condition,
      BedCondition.danger,
    );
    expect(
      tester.getTopLeft(inJournal('조치완료')).dy,
      lessThan(tester.getTopLeft(inJournal('지속관찰')).dy),
    );
    await _tap(tester, find.byTooltip('닫기'));
    expect(find.byType(Dialog), findsNothing);
    await _tap(tester, find.text('알림'));
    expect(find.byType(Dialog), findsOneWidget);
    expect(
      find.byKey(const ValueKey('alert-measurement-history')),
      findsOneWidget,
    );
    expect(find.text('처리할 알림 0'), findsOneWidget);
    expect(find.text('확인할 알림이 없습니다.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Pending actions show saving and a retryable save error', (
    tester,
  ) async {
    final store = _FailingActionStore();
    final controller = DashboardController(
      patientRepository: _PatientFixture(),
      vitalDataService: _ChangingVitals(),
      assignmentStore: store,
    );
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('알림'));

    final complete = find.widgetWithText(FilledButton, '조치완료');
    await tester.tap(complete);
    await tester.pump();
    expect(find.text('조치 저장 중…'), findsOneWidget);
    expect(tester.widget<FilledButton>(complete).onPressed, isNull);
    store.firstAction.completeError(StateError('테스트 저장 실패'));
    await tester.pumpAndSettle();
    expect(find.text('조치 저장 중…'), findsNothing);
    expect(find.textContaining('조치 저장 실패'), findsOneWidget);
    expect(tester.widget<FilledButton>(complete).onPressed, isNotNull);
    expect(find.text('처리할 알림 1'), findsOneWidget);

    await _tap(tester, complete);
    expect(find.textContaining('조치 저장 실패'), findsNothing);
    expect(find.text('처리할 알림 0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(1440, 960), const Size(1920, 1040)]) {
    testWidgets('Alert priority, readings and layout at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = DashboardController(
        patientRepository: _PatientFixture(),
        vitalDataService: _TimedAlertVitals(),
        assignmentStore: _MemoryStore(),
        clock: () => DateTime(2026, 8, 11, 8),
      );
      await tester.pumpWidget(
        RhcMonitorApp(createController: () => controller),
      );
      await tester.pumpAndSettle();
      expect(find.text('201-15호 낙상 의심!'), findsOneWidget);
      await _tap(tester, find.text('알림'));

      final panel = find.byKey(const ValueKey('alerts-dialog-panel'));
      final top = tester.getTopLeft(panel).dy;
      final pending = find.byKey(const ValueKey('alert-pending-list'));
      Finder locate(String bed) => find.byKey(ValueKey('priority-$bed'));
      final rows = ['201-15', '201-3', '201-5', '201-7'];
      final heights = rows
          .map((bed) => tester.getCenter(locate(bed)).dy)
          .toList();
      expect(heights, orderedEquals([...heights]..sort()));
      expect(find.text('경보 측정 08.11 07:40'), findsOneWidget);
      expect(find.text('심박 위험 55.4 BPM'), findsOneWidget);
      expect(find.text('낙상 의심'), findsWidgets);
      final complete = find.descendant(
        of: pending,
        matching: find.widgetWithText(FilledButton, '조치완료'),
      );
      expect(complete, findsNWidgets(4));
      expect(tester.getSize(complete.first).height, greaterThanOrEqualTo(48));
      expect(find.text('30분 후 다시 확인'), findsNothing);

      await _tap(tester, find.text('알림 이력'));
      final history = find.byKey(const ValueKey('alert-measurement-history'));
      Finder inHistory(String text) =>
          find.descendant(of: history, matching: find.text(text));
      expect(tester.getTopLeft(panel).dy, top);
      expect(tester.getBottomRight(panel).dy, lessThan(size.height));
      for (final text in ['심박 55 BPM', '호흡 27 RPM', '낙상 의심', '낙상 주의']) {
        expect(inHistory(text), findsOneWidget);
      }
      expect(inHistory('낙상 · 1.30'), findsNothing);
      await _tap(tester, find.text('조치 기록'));
      expect(find.text('조치 / 변경'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Pending alert omits a time when none was recorded', (
    tester,
  ) async {
    final controller = DashboardController(
      patientRepository: _PatientFixture(),
      vitalDataService: _ChangingVitals(),
      assignmentStore: _FailingTransitionStore(),
    );
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('알림'));
    expect(find.text('처리할 알림 1'), findsOneWidget);
    final pending = find.byKey(const ValueKey('alert-pending-list'));
    expect(
      find.descendant(
        of: pending,
        matching: find.byWidgetPredicate(
          (widget) => widget is Text && widget.style == alertTimeStyle,
        ),
      ),
      findsNothing,
    );
    expect(find.text('알림 로그를 저장하지 못했습니다.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('이름이나 호실을 누르면 해당 병상 설정이 열리고 변경 사항이 저장된다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 920));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = _controller(_MemoryStore());
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();

    expect(find.byTooltip('201-1 호실 설정'), findsNothing);
    expect(_cardText('201-1', '어르신'), findsOneWidget);
    expect(_cardText('201-2', '어르신'), findsNothing);
    await _tap(tester, find.text('예시 환자 가'));
    expect(find.text('201-1 · 호실 설정'), findsOneWidget);
    expect(find.text('201-1 · 베드 통계'), findsNothing);
    await tester.enterText(_bedSettingField('나이 (만)'), '75');
    await _tap(tester, find.text('환자 정보 저장'));
    expect(find.text('예시 환자 가'), findsOneWidget);
    expect(find.byTooltip('여 / 75'), findsOneWidget);
    expect(controller.allBeds.first.measurementsSince, isNull);

    await _tap(tester, find.text('201-2호'));
    expect(find.text('201-2 · 호실 설정'), findsOneWidget);
    await tester.enterText(_bedSettingField('환자 이름 *'), '신규 환자');
    await tester.enterText(_bedSettingField('환자 등록번호'), 'V2-123');
    await _tap(tester, find.text('환자 정보 저장'));
    expect(find.text('신규 환자'), findsOneWidget);
    expect(_cardText('201-2', '어르신'), findsOneWidget);
    final bed = controller.allBeds.firstWhere((bed) => bed.label == '201-2');
    expect(bed.patientId, 'V2-123');
    expect(bed.measurementsSince, isNotNull);
    expect(controller.vitalFor(bed), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('병상 설정과 두 기록 버튼은 키보드로도 각각 열린다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      RhcMonitorApp(createController: () => _controller(_MemoryStore())),
    );
    await tester.pumpAndSettle();

    final settings = find.bySemanticsLabel('201-1호 설정');
    final logs = find.bySemanticsLabel('201-1호 기록');
    expect(settings, findsOneWidget);
    expect(logs, findsNWidgets(2));
    for (final target in [settings, logs.first, logs.last]) {
      final node = tester.getSemantics(target);
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    }
    expect(tester.getSemantics(logs.first).value, '심박 73 BPM');
    expect(tester.getSemantics(logs.last).value, '호흡 18 RPM');
    for (final (label, title) in [
      ('201-1호', '호실 설정'),
      ('BPM', '베드 통계'),
      ('RPM', '베드 통계'),
    ]) {
      Focus.of(tester.element(_cardText('201-1', label))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('201-1 · $title'), findsOneWidget);
      await _tap(tester, find.byTooltip(title == '호실 설정' ? '호실 설정 닫기' : '닫기'));
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [
    const Size(1280, 800),
    const Size(1366, 768),
    const Size(1920, 1080),
  ]) {
    testWidgets('낙상 의심에만 네 면 경고를 표시하고 전체 화면에서도 배치를 유지한다 $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = DashboardController(
        patientRepository: _PatientFixture(),
        vitalDataService: _VitalFixture(),
        assignmentStore: _MemoryStore(),
        applyFullscreen: (_) async {},
      );
      await tester.pumpWidget(
        RhcMonitorApp(createController: () => controller),
      );
      await tester.pumpAndSettle();

      BorderSide side(String bed) {
        final material = tester.widget<Material>(
          find
              .descendant(
                of: find.byKey(ValueKey(bed)),
                matching: find.byType(Material),
              )
              .first,
        );
        return (material.shape! as RoundedRectangleBorder).side;
      }

      Rect bedRect(int number) =>
          tester.getRect(find.byKey(ValueKey('201-$number')));
      expect(bedRect(4).top, bedRect(1).top);
      expect(bedRect(5).left, bedRect(1).left);
      expect(bedRect(12).bottom, lessThanOrEqualTo(size.height));
      expect(_cardText('201-1', '정상'), findsOneWidget);
      expect(_cardText('201-3', '위험'), findsOneWidget);
      expect(_cardText('201-5', '주의'), findsOneWidget);
      expect(side('201-1').color, AppColors.cardBorder);
      expect(side('201-1').width, inInclusiveRange(2, 2.5));
      expect(side('201-3').color, AppColors.riskBorder);
      expect(side('201-3').width, inInclusiveRange(4, 5));
      expect(side('201-5').color, AppColors.watchBorder);
      expect(side('201-5').width, inInclusiveRange(3, 4));
      expect(find.text('낙상의심'), findsNothing);
      await _tap(tester, find.byTooltip('다음 페이지'));

      void checkFall() {
        final bed = find.byKey(const ValueKey('201-15'));
        final rect = tester.getRect(bed);
        final badge = _cardText('201-15', '낙상 의심');
        expect(tester.widget<Text>(badge).style!.color, Colors.white);
        expect(side('201-15').color, AppColors.statusRed);
        final thickness = side('201-15').width;
        expect(thickness, inInclusiveRange(12, 16));
        final tiles = find.descendant(of: bed, matching: find.byType(Ink));
        expect(tiles, findsNWidgets(2));
        for (var i = 0; i < 2; i++) {
          expect(
            tester.getRect(tiles.at(i)).bottom,
            lessThanOrEqualTo(rect.bottom - thickness),
          );
        }
        final marks = _cardText('201-15', '낙상의심');
        expect(marks, findsNWidgets(8));
        final centers = [
          for (var i = 0; i < 8; i++) tester.getCenter(marks.at(i)),
        ];
        expect(centers.where((p) => p.dy < rect.top + thickness), hasLength(3));
        expect(
          centers.where((p) => p.dy > rect.bottom - thickness),
          hasLength(3),
        );
        expect(
          centers.where((p) => p.dx < rect.left + thickness),
          hasLength(1),
        );
        expect(
          centers.where((p) => p.dx > rect.right - thickness),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
      }

      checkFall();
      if (size.width == 1366) {
        expect(side('201-15').width, inInclusiveRange(12, 16));
      }
      if (size.width == 1920) expect(side('201-15').width, 16);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pumpAndSettle();
      if (size.width == 1920) {
        expect(bedRect(16).bottom, lessThanOrEqualTo(size.height));
        expect(bedRect(16).top, greaterThan(bedRect(12).bottom));
      }
      if (find.text('201-15호').evaluate().isEmpty) {
        await _tap(tester, find.byTooltip('다음 페이지'));
      }
      checkFall();
      await tester.tapAt(tester.getCenter(_cardText('201-15', '낙상의심').first));
      await tester.pumpAndSettle();
      expect(find.text('201-15 · 호실 설정'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final size in [
    const Size(1280, 800),
    const Size(1366, 768),
    const Size(1920, 1080),
  ]) {
    testWidgets('마우스로 층과 상태를 펼치고 선택해도 한 줄 높이를 유지한다 $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        RhcMonitorApp(createController: () => _controller(_MemoryStore())),
      );
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      addTearDown(mouse.removePointer);
      final floor = _filter('전체회전');
      final status = _filter('전체 베드');
      final start = tester.getRect(status);
      final bed = find.byKey(const ValueKey('201-1'));
      final gridTop = tester.getTopLeft(bed).dy;
      expect(start.center.dy, tester.getCenter(floor).dy);
      expect(start.left - tester.getRect(floor).right, AppSpace.x8);
      expect(_filter('2층'), findsNothing);
      expect(_filter('위험'), findsNothing);
      await mouse.moveTo(tester.getCenter(floor));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final midway = tester.getRect(status).left;
      await tester.pumpAndSettle();
      expect(midway, greaterThan(start.left));
      expect(midway, lessThan(tester.getRect(status).left));
      expect(
        tester.getRect(_filter('7층')).right,
        lessThan(tester.getRect(status).left),
      );
      expect(tester.getRect(status).right, lessThanOrEqualTo(size.width));
      expect(tester.getTopLeft(bed).dy, gridTop);

      Future<void> pick(String label) async {
        final point = tester.getCenter(_filter(label));
        await mouse.moveTo(point);
        await mouse.down(point);
        await mouse.up();
        await tester.pumpAndSettle();
      }

      await pick('2층');
      expect(_filter('7층'), findsNothing);
      expect(find.text('2층 · 저장 기록 재생'), findsOneWidget);
      expect(
        find.descendant(of: status, matching: find.text('16')),
        findsOneWidget,
      );
      await mouse.moveTo(tester.getCenter(status));
      await tester.pumpAndSettle();
      for (final condition in BedCondition.values) {
        expect(_filter(condition.label).hitTestable(), findsOneWidget);
      }
      expect(tester.getTopLeft(bed).dy, gridTop);
      await pick('위험');
      expect(_filter('미배정'), findsNothing);
      expect(
        find.descendant(of: _filter('위험'), matching: find.text('2')),
        findsOneWidget,
      );
      expect(find.text('201-3호'), findsOneWidget);
      expect(find.text('201-15호'), findsOneWidget);
      expect(bed, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('필터 밖으로 이동하면 잠시 후 닫히고 돌아오면 열린 상태를 유지한다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1366, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      RhcMonitorApp(createController: () => _controller(_MemoryStore())),
    );
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(_filter('전체 베드')));
    await tester.pumpAndSettle();
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 250));
    expect(_filter('위험').hitTestable(), findsOneWidget);
    await mouse.moveTo(tester.getCenter(_filter('위험')));
    await tester.pump(const Duration(milliseconds: 350));
    expect(_filter('위험').hitTestable(), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pumpAndSettle();
    expect(_filter('위험'), findsNothing);
    expect(_filter('전체 베드'), findsOneWidget);
    expect(find.text('201-1호'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('터치와 Enter로 열고 전체 화면에서 Esc로 선택을 바꾸지 않고 닫는다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      RhcMonitorApp(createController: () => _controller(_MemoryStore())),
    );
    await tester.pumpAndSettle();
    await _tap(tester, _filter('전체회전'));
    await _tap(tester, _filter('3층'));
    await _tap(tester, _filter('전체 베드'));
    await _tap(tester, _filter('정상'));
    expect(find.text('301-1호'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    for (final (label, other) in [('3층', '전체회전'), ('정상', '전체 베드')]) {
      final trigger = Focus.of(
        tester.element(
          find.descendant(of: _filter(label), matching: find.text(label)),
        ),
      );
      trigger.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_filter(other), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(find.text(other))).hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_filter(other), findsNothing);
      expect(_filter(label), findsOneWidget);
      expect(trigger.hasFocus, isTrue);
      expect(find.text('전체 화면 종료'), findsOneWidget);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('전체 화면'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('측정 상태가 바뀌면 펼친 목록과 선택한 상태의 수량을 갱신한다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1366, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = DashboardController(
      patientRepository: _PatientFixture(),
      vitalDataService: _ChangingVitals(),
      assignmentStore: _MemoryStore(),
    );
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();
    await _tap(tester, _filter('전체 베드'));
    Finder dangerCount(String value) =>
        find.descendant(of: _filter('위험'), matching: find.text(value));
    expect(dangerCount('1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(dangerCount('0'), findsOneWidget);
    await _tap(tester, _filter('위험'));
    expect(find.text('선택한 상태에 해당하는 베드가 없습니다.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(dangerCount('1'), findsOneWidget);
    expect(find.text('201-3호'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Automatic rotation uses three rows and never mixes floors', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1500, 980));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = _controller(_MemoryStore());
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();

    expect(find.text('12뷰'), findsNothing);
    expect(find.textContaining('층 표시 중'), findsNothing);
    expect(find.text('201-12호'), findsOneWidget);
    expect(find.text('201-13호'), findsNothing);
    expect(find.text('301-1호'), findsNothing);
    double topFor(String bedLabel) =>
        tester.getTopLeft(find.byKey(ValueKey(bedLabel))).dy;
    expect({topFor('201-1'), topFor('201-5'), topFor('201-9')}, hasLength(3));
    expect({for (var i = 1; i <= 4; i++) topFor('201-$i')}, hasLength(1));

    await tester.pump(kRotationTick);
    await tester.pumpAndSettle();

    expect(find.text('201-13호'), findsOneWidget);
    expect(find.text('201-16호'), findsOneWidget);
    expect(find.text('301-1호'), findsNothing);

    await tester.pump(kRotationTick);
    await tester.pumpAndSettle();

    expect(find.text('301-1호'), findsOneWidget);
    expect(find.text('201-16호'), findsNothing);

    await tester.pump(kRotationTick);
    await tester.pumpAndSettle();

    expect(find.text('201-1호'), findsOneWidget);

    await _tap(tester, find.text('전체회전'));
    await _tap(tester, find.text('3층'));
    await tester.pump(kRotationTick);
    await tester.pumpAndSettle();

    expect(find.text('301-1호'), findsOneWidget);
    expect(find.text('201-1호'), findsNothing);

    await _tap(tester, find.text('3층'));
    await _tap(tester, find.text('전체회전'));
    await tester.binding.setSurfaceSize(const Size(820, 760));
    await tester.pumpAndSettle();
    expect({topFor('201-1'), topFor('201-5'), topFor('201-9')}, hasLength(3));
    expect(find.text('201-12호'), findsOneWidget);
    expect(find.text('201-13호'), findsNothing);
    expect(find.text('301-1호'), findsNothing);
    expect(
      tester.getBottomRight(find.byKey(const ValueKey('201-12'))).dy,
      lessThanOrEqualTo(760),
    );
    await _tap(tester, find.byTooltip('다음 페이지'));
    expect(find.text('201-13호'), findsOneWidget);
    expect(find.text('301-1호'), findsNothing);
    await _tap(tester, find.byTooltip('다음 페이지'));
    expect(find.text('301-1호'), findsOneWidget);
    expect(find.text('201-13호'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Full screen button, F11 and Escape keep the dashboard usable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1500, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _MemoryStore();
    final applied = <bool>[];
    final controller = DashboardController(
      patientRepository: _PatientFixture(),
      vitalDataService: _VitalFixture(),
      assignmentStore: store,
      applyFullscreen: (value) async => applied.add(value),
    );
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();

    expect(find.text('전체 화면'), findsOneWidget);
    expect(find.text('201-13호'), findsNothing);
    await _tap(tester, find.text('전체 화면'));
    expect(find.text('전체 화면 종료'), findsOneWidget);
    expect(find.text('201-13호'), findsOneWidget);
    expect((await store.loadSettings())!.fullscreen, isTrue);
    await _tap(tester, find.text('전체 화면 종료'));
    expect(find.text('전체 화면'), findsOneWidget);
    expect(find.text('201-13호'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    expect(find.text('전체 화면 종료'), findsOneWidget);
    await _tap(tester, find.text('알림'));
    expect(find.byType(Dialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controller.settings.fullscreen, isFalse);
    expect(find.byType(Dialog), findsOneWidget);
    await _tap(tester, find.byTooltip('닫기'));
    expect(find.text('전체 화면'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    expect(find.text('전체 화면 종료'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    expect(find.text('전체 화면'), findsOneWidget);
    expect(applied, [true, false, true, false, true, false]);
    expect((await store.loadSettings())!.fullscreen, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Remembered full screen restores the window and toolbar label', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1500, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _MemoryStore();
    await store.saveSettings(MonitorSettings(fullscreen: true));
    final applied = <bool>[];
    final controller = DashboardController(
      patientRepository: _PatientFixture(),
      vitalDataService: _VitalFixture(),
      assignmentStore: store,
      applyFullscreen: (value) async => applied.add(value),
    );
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();
    expect(applied, [true]);
    expect(find.text('전체 화면 종료'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'Full screen preference survives disk reloads and settings saves',
    () async {
      final dir = await Directory.systemTemp.createTemp('incare24-fullscreen-');
      addTearDown(() => dir.delete(recursive: true));
      final store = AssignmentStore(directory: dir);
      final original = _controller(store);
      await original.init();
      addTearDown(original.dispose);
      expect(original.settings.fullscreen, isFalse);
      await original.toggleFullscreen();
      // A settings dialog opened before the toggle must preserve the mode.
      await original.saveSettings(MonitorSettings());

      final applied = <bool>[];
      final reopened = DashboardController(
        patientRepository: _PatientFixture(),
        vitalDataService: _VitalFixture(),
        assignmentStore: AssignmentStore(directory: dir),
        applyFullscreen: (value) async => applied.add(value),
      );
      addTearDown(reopened.dispose);
      await reopened.init();
      expect(reopened.settings.fullscreen, isTrue);
      expect(applied, [true]);
      await reopened.exitFullscreen();
      expect((await store.loadSettings())!.fullscreen, isFalse);
      expect(applied, [true, false]);
      expect(
        MonitorSettings.fromJson(MonitorSettings().toJson()).fullscreen,
        isFalse,
      );
    },
  );

  testWidgets(
    'Bed cards separate absent, vacant and pending from measured values',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = _controller(_MemoryStore());
      await tester.pumpWidget(
        RhcMonitorApp(createController: () => controller),
      );
      await tester.pumpAndSettle();

      Finder within(String label, Finder finder) =>
          find.descendant(of: find.byKey(ValueKey(label)), matching: finder);

      Color? tileColor(String bed, String metric) {
        final label = within(bed, find.text(metric));
        final decorations = find.ancestor(
          of: label,
          matching: within(bed, find.byType(Ink)),
        );
        return (tester.widget<Ink>(decorations.first).decoration
                as BoxDecoration)
            .color;
      }

      expect(within('201-4', find.text('부재')), findsOneWidget);
      expect(within('201-4', find.text('예시 환자 4')), findsOneWidget);
      expect(within('201-4', find.text('—')), findsNWidgets(2));
      expect(find.text('낙상 미측정'), findsNothing);
      expect(find.text('낙상 없음'), findsNothing);
      expect(within('201-4', find.text('111')), findsNothing);
      expect(within('201-2', find.text('미배정')), findsOneWidget);
      expect(within('201-2', find.text('환자 미등록')), findsOneWidget);
      expect(within('201-6', find.text('측정 대기')), findsOneWidget);
      expect(tileColor('201-4', '심박'), const Color(0xFFF5F7FB));
      expect(tileColor('201-1', '심박'), const Color(0xFFF5F7FB));
      expect(tileColor('201-3', '심박 위험'), const Color(0xFFFDECEF));
      expect(tileColor('201-3', '호흡'), const Color(0xFFF5F7FB));
      expect(tileColor('201-5', '호흡 주의'), const Color(0xFFFFF2E1));
      expect(tileColor('201-5', '심박'), const Color(0xFFF5F7FB));
      expect(within('201-7', find.text('낙상 주의')), findsOneWidget);

      await _tap(tester, find.text('전체 베드'));
      await _tap(tester, _filter('부재'));
      expect(find.text('201-4호'), findsOneWidget);
      expect(find.text('201-1호'), findsNothing);
      expect(find.text('301-1호'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final size in [const Size(1024, 720), const Size(1920, 1080)]) {
    testWidgets('A layout places beds and alert controls at $size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        RhcMonitorApp(createController: () => _controller(_MemoryStore())),
      );
      await tester.pumpAndSettle();

      Rect bed(String label) => tester.getRect(find.byKey(ValueKey(label)));
      expect(bed('201-1').top, bed('201-2').top);
      expect(bed('201-1').right, lessThan(bed('201-2').left));
      if (size.width == 1024) {
        expect(bed('201-3').left, bed('201-1').left);
        expect(bed('201-3').top, greaterThan(bed('201-1').bottom));
        expect(bed('201-4').bottom, lessThanOrEqualTo(size.height));
      } else {
        expect(bed('201-1').top, bed('201-4').top);
        expect(bed('201-4').right, lessThan(size.width));
      }

      await _tap(tester, find.text('알림'));
      final panel = tester.getRect(
        find.byKey(const ValueKey('alerts-dialog-panel')),
      );
      expect(panel.left, greaterThan(0));
      expect(panel.right, lessThanOrEqualTo(size.width));
      expect(panel.bottom, lessThanOrEqualTo(size.height));
      expect(find.text('조치완료').hitTestable(), findsWidgets);
      await _tap(tester, find.text('추가 조치').first);
      expect(find.text('지속관찰').hitTestable(), findsOneWidget);
      expect(find.text('30분 후 다시 확인').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Priority list locates an off-floor bed on its actual page', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1366, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      RhcMonitorApp(createController: () => _controller(_MemoryStore())),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('전체회전'));
    await _tap(tester, find.text('3층'));
    await _tap(tester, find.text('전체 베드'));
    await _tap(tester, _filter('정상'));
    expect(find.text('201-15호'), findsNothing);
    expect(find.text('3층 · 저장 기록 재생'), findsOneWidget);
    final bed = find.byKey(const ValueKey('301-1'));
    final bedWidth = tester.getSize(bed).width;
    expect(find.byTooltip('알림창 열기'), findsNothing);
    await _tap(tester, find.text('알림'));
    expect(find.byType(Dialog), findsOneWidget);
    expect(tester.getSize(bed).width, bedWidth);
    expect(find.text('전체 층 알림'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('priority-201-15')));
    expect(find.byType(Dialog), findsNothing);

    expect(find.text('201-15호'), findsOneWidget);
    expect(find.text('201-1호'), findsNothing);
    expect(find.text('301-1호'), findsNothing);
    await tester.pump(kRotationTick * 3);
    await tester.pumpAndSettle();
    expect(find.text('201-15호'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('201-15호')).style!.color,
      Colors.white,
    );
    await _tap(tester, _cardText('201-15', 'RPM'));
    expect(find.text('201-15 · 베드 통계'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Snooze logs transitions and restores a reminder after 30 minutes',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var now = DateTime(2026, 11, 30, 8);
      final controller = DashboardController(
        patientRepository: _PatientFixture(),
        vitalDataService: _ChangingVitals(),
        assignmentStore: _MemoryStore(),
        clock: () => now,
      );
      await tester.pumpWidget(
        RhcMonitorApp(createController: () => controller),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('알림'));
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('처리할 알림 1'), findsOneWidget);
      expect(find.text('201-3호 심박 위험!'), findsOneWidget);
      await _tap(tester, find.text('추가 조치'));
      await _tap(tester, find.text('30분 후 다시 확인'));
      expect(find.text('201-3호 심박 위험!'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('확인할 알림이 없습니다.'), findsOneWidget);
      expect(find.text('처리할 알림 0'), findsOneWidget);
      expect(
        controller.alertJournal.any((e) => e['action'] == '보류 중 알림'),
        isTrue,
      );
      now = now.add(const Duration(minutes: 30));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('상태 · 재확인'), findsOneWidget);
      expect(find.text('재확인 11.30 08:30'), findsOneWidget);
      expect(find.text('처리할 알림 1'), findsOneWidget);
      await _tap(tester, find.text('조치완료'));
      await _tap(tester, find.text('알림 이력'));
      await _tap(tester, find.text('조치 기록'));
      expect(find.text('조치완료'), findsOneWidget);
      expect(find.text('재확인'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('Threshold boundaries include fractional readings without gaps', () {
    for (final r in [
      VitalRange.heartDefault,
      VitalRange.breathDefault,
      const VitalRange(5.5, 9, 15, 20.5),
    ]) {
      expect(r.classify(double.nan), isNot(VitalLevel.green));
      expect(r.classify(r.lowDanger - .01), VitalLevel.red);
      expect(r.classify(r.lowDanger), VitalLevel.orange);
      expect(r.classify(r.lowNormal - .01), VitalLevel.orange);
      expect(r.classify(r.lowNormal), VitalLevel.green);
      expect(r.classify(r.highNormal), VitalLevel.green);
      expect(r.classify(r.highNormal + .01), VitalLevel.orange);
      expect(r.classify(r.highDanger), VitalLevel.orange);
      expect(r.classify(r.highDanger + .01), VitalLevel.red);
    }
  });

  testWidgets(
    'Global settings apply ranges and room sizes to the floor dashboard',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1152, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = _controller(_MemoryStore());
      await tester.pumpWidget(
        RhcMonitorApp(createController: () => controller),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('전체 설정'));
      Future<void> enter(String key, String value) async {
        final field = find.byKey(ValueKey(key));
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pump();
      }

      await enter('hospital-name', '');
      await _tap(tester, find.text('설정 저장'));
      expect(find.text('병원 이름을 입력해 주세요.'), findsOneWidget);
      await enter('hospital-name', '  새솔요양병원 ');
      await _tap(tester, find.byKey(const ValueKey('settings-menu-alert')));
      await enter('range-0-0', '80');
      await _tap(tester, find.byKey(const ValueKey('settings-menu-hospital')));
      await _tap(tester, find.text('설정 저장'));
      expect(find.textContaining('심박의 낮은 쪽부터'), findsOneWidget);
      await enter('range-0-0', '50');
      await enter('range-1-3', '26');
      await _tap(tester, find.byKey(const ValueKey('settings-menu-hospital')));
      await enter('rooms-2', '2');
      await enter('beds-202-0', '1000');
      await _tap(tester, find.byKey(const ValueKey('settings-menu-update')));
      await _tap(tester, find.text('설정 저장'));
      expect(find.text('병원 정보 및 병상 구성'), findsOneWidget);
      expect(find.textContaining('202호 침대 수를 0~999'), findsOneWidget);
      await enter('beds-202-0', '3');
      await _tap(tester, find.text('설정 저장'));
      expect(find.byType(Dialog), findsNothing);
      expect(controller.roomsForFloor(2)['202'], [1, 2, 3]);
      expect(controller.roomsForFloor(3)['301'], [1, 2]);
      expect(controller.settings.hospitalName, '새솔요양병원');
      expect(find.text('새솔요양병원'), findsOneWidget); // header
      expect(find.text('바른요양병원'), findsNothing);
      expect(
        MonitorSettings.fromJson(controller.settings.toJson()).hospitalName,
        '새솔요양병원',
      );
      final heart = controller.alertStatistics.events.firstWhere(
        (a) => a.bed.label == '201-3' && a.metric == AlertMetric.heart,
      );
      expect(heart.level, VitalLevel.orange);
      final breath = controller.alertStatistics.events.firstWhere(
        (a) => a.bed.label == '201-5' && a.metric == AlertMetric.respiration,
      );
      expect(breath.level, VitalLevel.red);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('201-3')),
          matching: find.text('심박 주의'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('201-5')),
          matching: find.text('호흡 위험'),
        ),
        findsOneWidget,
      );
      await _tap(tester, find.text('전체회전'));
      await _tap(tester, find.text('2층'));
      await _tap(tester, find.byTooltip('다음 페이지'));
      await _tap(tester, find.text('202-3호'));
      expect(find.text('202-3 · 호실 설정'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'alert handles drag and step by keyboard, then persist together',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1024, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final store = _MemoryStore();
      final controller = _controller(store);
      await tester.pumpWidget(
        RhcMonitorApp(createController: () => controller),
      );
      await tester.pumpAndSettle();

      Finder key(String name) => find.byKey(ValueKey(name));
      String text(String name) => tester
          .widget<TextField>(
            find.descendant(of: key(name), matching: find.byType(TextField)),
          )
          .controller!
          .text;
      Future<void> openAlert() async {
        await _tap(tester, find.text('전체 설정'));
        await _tap(tester, key('settings-menu-alert'));
      }

      await openAlert();
      final heartLowDanger = key('range-handle-0-0');
      await tester.drag(heartLowDanger, const Offset(-30, 0));
      await tester.pumpAndSettle();
      final dragged = int.parse(text('range-0-0'));
      expect(dragged, inInclusiveRange(51, 57));
      expect(key('settings-dirty-alert'), findsOneWidget);

      // The dragged handle has focus, and Tab advances to the next handle.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(text('range-0-0'), '${dragged + 1}');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(text('range-0-1'), '69');

      Future<void> scrollToBreath() async {
        await tester.scrollUntilVisible(
          key('range-handle-1-3'),
          200,
          scrollable: find
              .ancestor(of: key('range-0-0'), matching: find.byType(Scrollable))
              .first,
        );
      }

      await scrollToBreath();
      await _tap(tester, key('range-handle-1-3'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(text('range-1-3'), '31');
      await _tap(tester, find.text('설정 저장'));
      expect(find.byType(Dialog), findsNothing);
      expect(controller.settings.heart.boundaries, [dragged + 1, 69, 85, 94]);
      expect(controller.settings.breath.boundaries, [10, 15, 25, 31]);
      expect(
        (await store.loadSettings())!.heart.boundaries,
        controller.settings.heart.boundaries,
      );
      expect(
        (await store.loadSettings())!.breath.boundaries,
        controller.settings.breath.boundaries,
      );

      await openAlert();
      expect(text('range-0-0'), '${dragged + 1}');
      await scrollToBreath();
      expect(text('range-1-3'), '31');
      expect(key('settings-dirty-alert'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'alert handles enforce strict outside edges and allow equal normal',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1152, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = _controller(_MemoryStore());
      await tester.pumpWidget(
        RhcMonitorApp(createController: () => controller),
      );
      await tester.pumpAndSettle();
      Finder key(String name) => find.byKey(ValueKey(name));
      Finder handle(int i) => key('range-handle-0-$i');
      String text(int i) => tester
          .widget<TextField>(
            find.descendant(
              of: key('range-0-$i'),
              matching: find.byType(TextField),
            ),
          )
          .controller!
          .text;
      Future<void> drag(int i, double distance) async {
        await tester.drag(handle(i), Offset(distance, 0));
        await tester.pumpAndSettle();
      }

      await _tap(tester, find.text('전체 설정'));
      await _tap(tester, key('settings-menu-alert'));
      await drag(0, 270);
      expect(text(0), '69');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(text(0), '69');

      await drag(1, 270);
      expect(text(1), '85');
      expect(text(2), '85');
      expect(
        tester.getCenter(handle(1)).dx,
        lessThan(tester.getCenter(handle(2)).dx),
      );
      await drag(2, -220);
      expect(text(2), '85');
      await drag(3, -220);
      expect(text(3), '86');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(text(3), '86');

      final before = tester.getCenter(handle(2)).dx;
      await tester.enterText(key('range-0-3'), '190.5');
      await tester.pumpAndSettle();
      expect(text(3), '190.5');
      expect(tester.getCenter(handle(2)).dx, lessThan(before));
      expect(find.textContaining('190.5 초과'), findsOneWidget);

      await _tap(tester, find.text('설정 저장'));
      expect(controller.settings.heart.boundaries, [69, 85, 85, 190.5]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('settings retain drafts, route validation, and confirm closing', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1024, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _MemoryStore();
    final controller = _controller(store);
    await tester.pumpWidget(RhcMonitorApp(createController: () => controller));
    await tester.pumpAndSettle();

    Finder key(String value) => find.byKey(ValueKey(value));
    Future<void> select(String menu) =>
        _tap(tester, key('settings-menu-$menu'));
    Future<void> enter(String field, String value) async {
      await tester.enterText(key(field), value);
      await tester.pumpAndSettle();
    }

    await _tap(tester, find.text('전체 설정'));
    final menus = find.byWidgetPredicate(
      (widget) =>
          widget is TextButton &&
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('settings-menu-'),
    );
    expect(tester.widgetList<TextButton>(menus).map((menu) => menu.key), const [
      ValueKey('settings-menu-hospital'),
      ValueKey('settings-menu-alert'),
      ValueKey('settings-menu-hub'),
      ValueKey('settings-menu-modules'),
      ValueKey('settings-menu-update'),
    ]);
    await enter('hospital-name', '새봄요양병원');
    await enter('rooms-2', '2');
    await select('hub');
    await _tap(tester, key('live-source'));
    await enter('hub-url', 'not-a-url');
    await select('update');
    final autoUpdateBefore = controller.settings.autoUpdate;
    await _tap(tester, key('auto-update-switch'));
    expect(key('settings-dirty-hospital'), findsOneWidget);
    expect(key('settings-dirty-hub'), findsOneWidget);
    expect(key('settings-dirty-update'), findsOneWidget);
    expect(find.text('3개 메뉴에 저장하지 않은 변경사항이 있습니다.'), findsOneWidget);

    await _tap(tester, find.text('설정 저장'));
    expect(find.text('실시간 데이터 연결'), findsOneWidget);
    expect(find.textContaining('형식으로 입력해 주세요.'), findsOneWidget);
    expect(
      tester.widget<TextField>(key('hub-url')).controller!.text,
      'not-a-url',
    );
    await enter('hub-url', 'https://192.0.2.10:8770');
    await _tap(tester, find.text('설정 저장'));
    expect(find.textContaining('다른 PC의 허브에는 허브 접속 코드가 필요합니다.'), findsOneWidget);
    expect(key('hub-access-code').hitTestable(), findsOneWidget);

    await _tap(tester, key('live-source'));
    expect(key('settings-dirty-hub'), findsNothing);
    expect(find.text('2개 메뉴에 저장하지 않은 변경사항이 있습니다.'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('저장하지 않은 변경사항'), findsOneWidget);
    await _tap(tester, find.text('계속 편집'));
    await select('hospital');
    expect(
      tester.widget<TextField>(key('hospital-name')).controller!.text,
      '새봄요양병원',
    );
    await _tap(tester, find.text('설정 저장'));
    expect(find.byType(Dialog), findsNothing);
    expect(controller.settings.hospitalName, '새봄요양병원');
    expect(controller.settings.hubUrl, isNull);
    expect(controller.settings.autoUpdate, !autoUpdateBefore);
    expect((await store.loadSettings())?.hospitalName, '새봄요양병원');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Bulk edits and floor drafts are isolated, cancel discards them',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = _controller(_MemoryStore());
      await tester.pumpWidget(
        RhcMonitorApp(createController: () => controller),
      );
      await tester.pumpAndSettle();
      Future<void> openFloor() async {
        await _tap(tester, find.text('전체 설정'));
        await _tap(
          tester,
          find.byKey(const ValueKey('settings-menu-hospital')),
        );
        await _tap(tester, find.byKey(const ValueKey('settings-floor')));
        await _tap(tester, find.text('1층').last);
      }

      Future<void> enter(String key, String value) async {
        final field = find.byKey(ValueKey(key));
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pump();
      }

      await openFloor();
      await enter('rooms-1', '3');
      await enter('bulk-1', '2');
      await _tap(tester, find.text('이 층에 일괄 적용'));
      expect(find.text('침대 총 6개'), findsOneWidget);
      await _tap(tester, find.text('취소'));
      expect(find.text('저장하지 않은 변경사항'), findsOneWidget);
      await _tap(tester, find.text('저장하지 않고 닫기'));
      expect(controller.roomsForFloor(1), isEmpty);
      await openFloor();
      await enter('rooms-1', '3');
      await enter('bulk-1', '2');
      await _tap(tester, find.text('이 층에 일괄 적용'));
      await enter('beds-102-1', '4');
      await _tap(tester, find.byKey(const ValueKey('settings-floor')));
      await _tap(tester, find.text('3층').last);
      await _tap(tester, find.text('설정 저장'));
      expect(controller.roomsForFloor(1), {
        '101': [1, 2],
        '102': [1, 2, 3, 4],
        '103': [1, 2],
      });
      expect(controller.roomsForFloor(3), {
        '301': [1, 2],
      });
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'Layout and thresholds survive restart; occupied reductions leave settings intact',
    () async {
      final dir = await Directory.systemTemp.createTemp('incare24-settings-');
      addTearDown(() => dir.delete(recursive: true));
      final store = AssignmentStore(directory: dir);
      final c = _controller(store);
      await c.init();
      addTearDown(c.dispose);
      final initial = c.roomsForFloor(2);
      final preset = MonitorSettings(
        heart: const VitalRange(50, 70, 85, 94),
        floorOverrides: {
          2: {
            ...initial,
            '205': [2, 4],
          },
        },
      );
      await c.saveSettings(preset);
      await c.saveAssignment(_PatientFixture.bed(4, '새 배정', room: '205'));
      final invalid = MonitorSettings(
        floorOverrides: {
          2: {
            ...initial,
            '205': [2],
          },
        },
      );
      await expectLater(c.saveSettings(invalid), throwsA(isA<StateError>()));
      expect(c.settings.heart.lowDanger, 50);
      final reopened = _controller(store);
      await reopened.init();
      addTearDown(reopened.dispose);
      expect(reopened.settings.heart.lowDanger, 50);
      expect(reopened.roomsForFloor(2)['205'], [2, 4]);
      expect(
        reopened.allBeds.firstWhere((b) => b.label == '205-4').name,
        '새 배정',
      );
      await reopened.saveAssignment(Bed.empty('205', 4));
      await reopened.saveSettings(invalid);
      expect(reopened.roomsForFloor(2)['205'], [2]);
    },
  );

  test(
    'V2 assignments persist when the application reloads its data',
    () async {
      final dir = await Directory.systemTemp.createTemp('incare24-v2-test-');
      addTearDown(() async {
        final file = File(
          '${dir.path}${Platform.pathSeparator}bed-assignments.json',
        );
        if (await file.exists()) await file.delete();
        await dir.delete(recursive: true);
      });
      final original = _controller(AssignmentStore(directory: dir));
      addTearDown(original.dispose);
      await original.init();
      await original.saveAssignment(_PatientFixture.bed(2, '저장 환자', id: 'SV2'));
      await original.saveAssignment(
        _PatientFixture.bed(1, '예시 환자 가', age: '77'),
      );

      final reopened = _controller(AssignmentStore(directory: dir));
      addTearDown(reopened.dispose);
      await reopened.init();
      expect(reopened.allBeds.first.age, '77');
      final saved = reopened.allBeds.firstWhere((bed) => bed.label == '201-2');
      expect(saved.patientId, 'SV2');
      expect(saved.name, '저장 환자');
      expect(reopened.vitalFor(saved), isNull);
    },
  );
}

Finder _filter(String label) => find.descendant(
  of: find.byType(DashboardFilters),
  matching: find.widgetWithText(FilledButton, label),
);

Finder _cardText(String bed, String text) =>
    find.descendant(of: find.byKey(ValueKey(bed)), matching: find.text(text));

Finder _bedSettingField(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.label == label,
  ),
  matching: find.byType(TextFormField),
);

const _heartCaptureKey = ValueKey('heart-capture');
final _heartCaptureDir = Platform.environment['HEART_CAPTURE_DIR'];

Future<void> _captureHeart(WidgetTester tester, String name) async {
  if (_heartCaptureDir == null) return;
  await tester.runAsync(() async {
    for (final element in tester.elementList(find.byType(Image))) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_heartCaptureKey),
    );
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ImageByteFormat.png);
      final file = File('$_heartCaptureDir/$name.png');
      await file.writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

DashboardController _controller(AssignmentStore store) => DashboardController(
  patientRepository: _PatientFixture(),
  vitalDataService: _VitalFixture(),
  assignmentStore: store,
);

class _PatientFixture extends PatientRepository {
  static Bed bed(
    int number,
    String name, {
    String id = '0012',
    String age = '72',
    String room = '201',
  }) => Bed(
    room: room,
    bedNo: number,
    name: name,
    patientId: id,
    age: age,
    gender: '여',
    bloodType: '-',
    disease: '-',
    notes: '-',
  );

  @override
  Future<Map<String, List<Bed>>> loadRooms() async => {
    '201': [
      bed(1, '예시 환자 가'),
      Bed.empty('201', 2),
      bed(3, '예시 환자 나'),
      for (var i = 4; i <= 16; i++) bed(i, '예시 환자 $i', id: 'V2-$i'),
    ],
    '301': [
      bed(1, '3층 환자 가', id: 'V2-301-1', room: '301'),
      bed(2, '3층 환자 나', id: 'V2-301-2', room: '301'),
    ],
  };
}

class _VitalFixture extends VitalDataService {
  @override
  Future<void> preload(
    Iterable<String> rooms,
    Map<String, List<int>> bedNumbers,
  ) async {}

  @override
  int get maxRowCount => 1;

  @override
  List<VitalRow> rowsOf(String label) => [
    if (label != '201-6')
      VitalRow(
        recordedAt: DateTime(2026, 8, 11, 8),
        heart: switch (label) {
          '201-3' => 55,
          '201-15' => 65,
          '201-4' => 111,
          _ => 73,
        },
        resp: label == '201-5' ? 27 : 18,
        fall: switch (label) {
          '201-4' => 2.1,
          '201-7' => 1.3,
          '201-15' => 1.8,
          _ => 0,
        },
      ),
  ];
}

class _HeartVitals extends _VitalFixture {
  @override
  int get maxRowCount => 2;

  @override
  List<VitalRow> rowsOf(String label) => [
    if (label == '201-3')
      VitalRow(
        recordedAt: DateTime(2026, 8, 11, 7, 59),
        heart: 80,
        resp: 18,
        fall: 0,
      ),
    ...super.rowsOf(label),
  ];
}

class _ChangingVitals extends _VitalFixture {
  @override
  int get maxRowCount => 2;

  @override
  List<VitalRow> rowsOf(String label) => label == '201-3'
      ? const [
          VitalRow(heart: 55, resp: 18, fall: 0),
          VitalRow(heart: 75, resp: 18, fall: 0),
        ]
      : const [];
}

class _TimedAlertVitals extends _VitalFixture {
  @override
  List<VitalRow> rowsOf(String label) => switch (label) {
    '201-15' => [_row(40, fall: 1.8)],
    '201-3' => [_row(50, heart: 55.4)],
    '201-5' => [_row(10, resp: 27.3)],
    '201-7' => [_row(20, fall: 1.3)],
    _ => const [],
  };

  VitalRow _row(
    int minutes, {
    double heart = 73,
    double resp = 18,
    double fall = 0,
  }) => VitalRow(
    recordedAt: DateTime(2026, 8, 11, 7, minutes),
    heart: heart,
    resp: resp,
    fall: fall,
  );
}

class _HistoryVitals extends _VitalFixture {
  @override
  List<VitalRow> rowsOf(String label) {
    final latestDay = DateTime(2026, 8, 11, 8);
    VitalRow at(DateTime time, double heart) =>
        VitalRow(recordedAt: time, heart: heart, resp: 18, fall: 0);
    return switch (label) {
      '201-3' => [
        at(DateTime(2026, 8, 5, 8), 51),
        for (var i = 0; i < 13; i++) ...[
          at(
            latestDay.add(Duration(minutes: i * 2)),
            i == 0 ? 62 : (i == 12 ? 67 : 65),
          ),
          at(latestDay.add(Duration(minutes: i * 2 + 1)), 73),
        ],
      ],
      '301-1' => [at(latestDay.add(const Duration(hours: 1)), 52)],
      _ => const [],
    };
  }
}

class _MemoryStore extends AssignmentStore {
  final entries = <Map<String, dynamic>>[];
  @override
  Future<List<Map<String, dynamic>>> loadAlertEntries() async =>
      List.of(entries);
  @override
  Future<void> appendAlertEntries(List<Map<String, dynamic>> values) async =>
      entries.addAll(values);

  Map<String, Bed> _beds = {};
  MonitorSettings? _settings;

  @override
  Future<MonitorSettings?> loadSettings() async => _settings;

  @override
  Future<void> saveSettings(MonitorSettings value) async {
    _settings = value;
  }

  @override
  Future<Map<String, Bed>> load() async => _beds;

  @override
  Future<void> save(Iterable<Bed> beds) async {
    _beds = {for (final bed in beds) bed.label: bed};
  }
}

class _FailingActionStore extends _MemoryStore {
  final firstAction = Completer<void>();
  bool _attempted = false;

  @override
  Future<void> appendAlertEntries(List<Map<String, dynamic>> values) async {
    if (!_attempted && values.any((entry) => entry['action'] == '조치완료')) {
      _attempted = true;
      await firstAction.future;
    }
    await super.appendAlertEntries(values);
  }
}

class _FailingTransitionStore extends _MemoryStore {
  @override
  Future<void> appendAlertEntries(List<Map<String, dynamic>> values) async =>
      throw StateError('테스트 상태 기록 실패');
}
