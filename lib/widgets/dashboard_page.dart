import 'dart:async';
import 'dart:math' as math;

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/bed.dart';
import '../models/vital_level.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';
import 'alert_presentation.dart';
import 'alerts_dialog.dart';
import 'dashboard_bed.dart';
import 'dashboard_toolbar.dart';
import 'dashboard_update_dialog.dart';
import 'global_settings_dialog.dart';
import 'record_page.dart';
import 'registration_dialog.dart';
import 'statistics_page.dart';

const _cardColumns = 4;
const _maxCardRows = 3;
const _minCardHeight = 124.0;
const _maxCardHeight = 174.0;
const _paginationHeight = 58.0;
const _tabular = AppType.tabular;

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  final _locatedCard = GlobalKey();
  String? _locatedBed;
  int _floor = 0;
  int _page = 0;
  int _pageCapacity = _cardColumns * _maxCardRows;
  BedCondition? _statusFilter;
  DateTime? _resumeAt;
  Timer? _rotation;

  @override
  void initState() {
    super.initState();
    _rotation = Timer.periodic(kRotationTick, (_) {
      if (_floor != 0 ||
          ModalRoute.of(context)?.isCurrent == false ||
          (_resumeAt?.isAfter(DateTime.now()) ?? false)) {
        return;
      }
      final controller = context.read<DashboardController>();
      final pages = _bedPages(_floorBeds(controller)).length;
      if (pages > 1) {
        setState(() => _page = (_page.clamp(0, pages - 1) + 1) % pages);
      }
    });
  }

  @override
  void dispose() {
    _rotation?.cancel();
    super.dispose();
  }

  Iterable<DashboardBed> _floorBeds(DashboardController controller) =>
      controller.allBeds
          .where((bed) => _floor == 0 || bed.floor == _floor)
          .map(
            (bed) => DashboardBed(
              bed,
              controller.vitalFor(bed),
              controller.settings,
            ),
          );

  bool _matchesStatus(DashboardBed bed) =>
      _statusFilter == null || bed.status == _statusFilter;

  List<List<DashboardBed>> _bedPages(
    Iterable<DashboardBed> beds, {
    int? capacity,
  }) {
    final size = capacity ?? _pageCapacity;
    final byFloor = <int, List<DashboardBed>>{};
    for (final bed in beds.where(_matchesStatus)) {
      byFloor.putIfAbsent(bed.bed.floor, () => []).add(bed);
    }
    final floors = byFloor.keys.toList()..sort();
    return [
      for (final floor in floors)
        for (var start = 0; start < byFloor[floor]!.length; start += size)
          byFloor[floor]!.skip(start).take(size).toList(),
    ];
  }

  List<List<DashboardBed>> _resizePages(
    Iterable<DashboardBed> beds,
    int capacity,
  ) {
    final previous = _bedPages(beds);
    if (capacity == _pageCapacity) return previous;
    final anchor =
        _locatedBed ??
        (previous.isEmpty
            ? null
            : previous[_page.clamp(0, previous.length - 1)].first.bed.label);
    _pageCapacity = capacity;
    final pages = _bedPages(beds);
    final index = pages.indexWhere(
      (page) => page.any((bed) => bed.bed.label == anchor),
    );
    if (index >= 0) _page = index;
    return pages;
  }

  void _locateBed(Bed bed) {
    final controller = context.read<DashboardController>();
    setState(() {
      _floor = bed.floor;
      _statusFilter = null;
      final pages = _bedPages(_floorBeds(controller));
      _page = pages.indexWhere(
        (page) => page.any((item) => item.bed.label == bed.label),
      );
      _locatedBed = bed.label;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _locatedCard.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  Future<void> _showAlerts(
    DashboardController controller, {
    required bool openPending,
  }) async {
    final bed = await showAlertsDialog(
      context,
      controller,
      openPending: openPending,
    );
    if (mounted && bed != null) _locateBed(bed);
  }

  void _openStatistics(DashboardController controller, Bed patient) {
    showRecordDialog(
      context,
      (_) => StatisticsPage(
        history: controller.measurementHistory,
        patient: patient,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildDashboard);

  Widget _buildDashboard(BuildContext context, BoxConstraints constraints) {
    final compactHeader =
        constraints.maxWidth < 1200 || constraints.maxHeight < 840;
    final inset = compactHeader ? AppSpace.x20 : AppSpace.x32;
    final cardGap = compactHeader ? AppSpace.x12 : AppSpace.x16;
    final columns =
        constraints.maxWidth >= 900 &&
            constraints.maxWidth <= 1100 &&
            constraints.maxHeight < 800
        ? 2
        : _cardColumns;
    final width = constraints.maxWidth - 2 * inset;
    final controller = context.watch<DashboardController>();
    final release = controller.dashboardUpdate;
    final updateSeconds = controller.autoUpdateSecondsLeft;
    final installingUpdate = controller.installingUpdate;
    void showUpdate() => showDashboardUpdateDialog(context, controller);
    final updateBanner = switch ((installingUpdate, release, updateSeconds)) {
      (true, _, _) => DashboardUpdateBanner.downloading(
        bytesReceived: controller.updateReceived,
        totalBytes: release?.size,
      ),
      (false, final release?, final seconds?) =>
        DashboardUpdateBanner.countdown(
          release: release,
          secondsLeft: seconds,
          onInstall: showUpdate,
          onPostpone: controller.postponeAutoUpdate,
        ),
      _ => null,
    };
    final all = controller.allBeds
        .map(
          (bed) =>
              DashboardBed(bed, controller.vitalFor(bed), controller.settings),
        )
        .toList();
    final alerts = pendingAlertReadings(controller, all);
    DashboardBed? featured = alerts.firstOrNull;
    if (featured != null) {
      final candidates = {
        for (final r in alerts.where((r) => r.status == featured!.status))
          controller.alertKey(r.bed): r,
      };
      for (final entry in controller.alertJournal.reversed) {
        final r = candidates[entry['key']];
        if (r != null &&
            (entry.containsKey('signal') || entry['action'] == '재확인')) {
          featured = r;
          break;
        }
      }
    }
    final beds = _floor == 0
        ? all
        : all.where((item) => item.bed.floor == _floor).toList();
    final counts = {for (final status in BedCondition.values) status: 0};
    for (final bed in beds) {
      counts.update(bed.status, (count) => count + 1);
    }
    final cardWidth = ((width - cardGap * (columns - 1)) / columns).clamp(
      0.0,
      double.infinity,
    );
    final patients = beds.length - counts[BedCondition.vacant]!;
    final absent = counts[BedCondition.absent]!;
    final pending = counts[BedCondition.pending]!;

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: DashboardToolbar(
            pendingAlertCount: alerts.length,
            onAlerts: () =>
                _showAlerts(controller, openPending: alerts.isNotEmpty),
            onSettings: () => showGlobalSettings(context, controller),
            dashboardUpdate: release?.version,
            onDashboardUpdate: installingUpdate ? null : showUpdate,
            autoUpdateWaitsForAlerts: controller.autoUpdateWaitsForAlerts,
            autoUpdateError: controller.autoUpdateError,
          ),
        ),
        SliverToBoxAdapter(
          child: _DashboardHeader(
            compact: compactHeader,
            inset: inset,
            scope: _floor == 0 ? '전체 층' : '$_floor층',
            patients: patients,
            present: patients - pending - absent,
            absent: absent,
            pending: pending,
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            inset,
            compactHeader ? AppSpace.x12 : AppSpace.x24,
            inset,
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: compactHeader ? AppSpace.x8 : AppSpace.x16,
              children: [
                ?updateBanner,
                if (featured != null)
                  _HeaderAlert(
                    reading: featured,
                    count: alerts.length,
                    compact: compactHeader,
                    onTap: () => _showAlerts(controller, openPending: true),
                  ),
                Wrap(
                  spacing: AppSpace.x8,
                  runSpacing: AppSpace.x8,
                  children: [
                    for (final floor in [0, ...controller.floors])
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: Size(54, compactHeader ? 36 : 44),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.x16,
                          ),
                          backgroundColor: floor == _floor
                              ? AppColors.floorBtnSelected
                              : AppColors.cardBg,
                          foregroundColor: floor == _floor
                              ? Colors.white
                              : AppColors.brandInk,
                          side: BorderSide(
                            color: floor == _floor
                                ? AppColors.floorBtnSelected
                                : AppColors.strongBorder,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          textStyle: compactHeader
                              ? AppType.caption
                              : AppType.button,
                        ),
                        onPressed: () => setState(() {
                          _floor = floor;
                          _locatedBed = null;
                          _page = 0;
                          _resumeAt = null;
                        }),
                        child: Text(floor == 0 ? '전체회전' : '$floor층'),
                      ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _StatusFilterChip(
                      compact: compactHeader,
                      count: beds.length,
                      selected: _statusFilter == null,
                      onTap: () => _selectStatus(null),
                    ),
                    for (final status in BedCondition.values)
                      _StatusFilterChip(
                        compact: compactHeader,
                        status: status,
                        count: counts[status]!,
                        selected: _statusFilter == status,
                        onTap: () => _selectStatus(status),
                      ),
                  ],
                ),
                const SizedBox.shrink(),
              ],
            ),
          ),
        ),
        SliverLayoutBuilder(
          builder: (context, constraints) {
            final gridHeight =
                constraints.viewportMainAxisExtent -
                constraints.precedingScrollExtent -
                inset;
            final minHeight = columns == 2 ? _maxCardHeight : _minCardHeight;
            int rowsFor(double height) => math.max(
              _maxCardRows,
              ((height + cardGap) / (minHeight + cardGap)).floor(),
            );
            var rows = _maxCardRows;
            var capacity = _cardColumns * rows;
            if (controller.settings.fullscreen) {
              rows = rowsFor(gridHeight);
              if (_bedPages(beds, capacity: columns * rows).length > 1) {
                rows = rowsFor(gridHeight - _paginationHeight);
              }
              capacity = columns * rows;
            }
            final bedPages = _resizePages(beds, capacity);
            final pages = bedPages.length;
            final page = _page.clamp(0, pages > 0 ? pages - 1 : 0);
            final visible = pages == 0
                ? const <DashboardBed>[]
                : bedPages[page];
            final cardHeight = columns == 2
                ? _maxCardHeight
                : ((gridHeight -
                              (pages > 1 ? _paginationHeight : 0) -
                              cardGap * (rows - 1)) /
                          rows)
                      .clamp(_minCardHeight, _maxCardHeight);
            return SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 0, inset, inset),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (visible.isEmpty)
                      RecordCard(
                        child: RecordEmpty(
                          message: beds.isEmpty
                              ? '선택한 층에 등록된 베드가 없습니다.'
                              : '선택한 상태에 해당하는 베드가 없습니다.',
                        ),
                      )
                    else
                      Wrap(
                        spacing: cardGap,
                        runSpacing: cardGap,
                        children: [
                          for (final bed in visible)
                            SizedBox(
                              key: _locatedBed == bed.bed.label
                                  ? _locatedCard
                                  : null,
                              width: cardWidth,
                              height: cardHeight,
                              child: _BedCard(
                                key: ValueKey(bed.bed.label),
                                data: bed,
                                located: _locatedBed == bed.bed.label,
                                onStatisticsTap: () =>
                                    _openStatistics(controller, bed.bed),
                                onSettingsTap: () =>
                                    showBedRegistrationDialog(context, bed.bed),
                              ),
                            ),
                        ],
                      ),
                    if (pages > 1)
                      RecordPagination(
                        page: page,
                        pageCount: pages,
                        onPageChanged: (page) => setState(() {
                          _locatedBed = null;
                          _page = page;
                          _resumeAt = DateTime.now().add(kResumeDelay);
                        }),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  void _selectStatus(BedCondition? status) {
    setState(() {
      _locatedBed = null;
      _statusFilter = status;
      _page = 0;
      _resumeAt = DateTime.now().add(kResumeDelay);
    });
  }
}

class _DashboardHeader extends StatelessWidget {
  const _DashboardHeader({
    required this.compact,
    required this.inset,
    required this.scope,
    required this.patients,
    required this.present,
    required this.absent,
    required this.pending,
  });

  final bool compact;
  final double inset;
  final String scope;
  final int patients, present, absent, pending;

  @override
  Widget build(BuildContext context) {
    final hospitalName = context.select(
      (DashboardController c) => c.settings.hospitalName,
    );
    final live = context.select((DashboardController c) => c.isLive);
    return Container(
      constraints: BoxConstraints(minHeight: compact ? 68 : 84),
      padding: EdgeInsets.symmetric(horizontal: inset, vertical: AppSpace.x8),
      color: AppColors.sidebarActiveBg,
      alignment: Alignment.center,
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppSpace.x24,
          runSpacing: AppSpace.x4,
          children: [
            Wrap(
              spacing: compact ? AppSpace.x12 : AppSpace.x24,
              runSpacing: AppSpace.x4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    hospitalName,
                    style: (compact ? AppType.section : AppType.title).copyWith(
                      color: AppColors.sidebarTextActive,
                    ),
                  ),
                ),
                Text(
                  '$scope · ${live ? '실시간 레이더' : '저장 기록 재생'}',
                  style: AppType.meta.copyWith(color: AppColors.sidebarText),
                ),
              ],
            ),
            Wrap(
              spacing: compact ? AppSpace.x12 : AppSpace.x24,
              runSpacing: AppSpace.x4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _HeaderMetric(compact ? '등록' : '등록 환자', patients),
                _HeaderMetric('재실', present),
                _HeaderMetric('부재', absent),
                _HeaderMetric('측정 대기', pending),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderAlert extends StatelessWidget {
  const _HeaderAlert({
    required this.reading,
    required this.count,
    required this.compact,
    required this.onTap,
  });

  final DashboardBed reading;
  final int count;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final condition = reading.status;
    final level = condition == BedCondition.danger
        ? VitalLevel.red
        : VitalLevel.orange;
    final fallSuspected = reading.fall == VitalLevel.red;
    final metrics = [
      if (reading.fall == level && !fallSuspected) '낙상',
      if (reading.heart == level) '심박',
      if (reading.breath == level) '호흡',
    ];
    final reasons = [
      if (fallSuspected) '낙상 의심',
      if (metrics.isNotEmpty) '${metrics.join("·")} ${condition.label}',
    ];
    final message = reasons.isEmpty
        ? '${reading.bed.label}호 재확인!'
        : '${reading.bed.label}호 ${reasons.join("·")}!';
    return Semantics(
      liveRegion: true,
      child: Material(
        color: condition.tint,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(AppSpace.r12),
          side: BorderSide(color: condition.border),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: const BorderRadius.all(AppSpace.r12),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: compact ? 50 : 64),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? AppSpace.x12 : AppSpace.x20,
                vertical: AppSpace.x4,
              ),
              child: Row(
                children: [
                  AlertSeverityLabel(condition),
                  const SizedBox(width: AppSpace.x12),
                  Expanded(
                    child: Text(
                      message,
                      style: (compact ? AppType.loud : AppType.section)
                          .copyWith(color: condition.color),
                    ),
                  ),
                  const SizedBox(width: AppSpace.x8),
                  FilledButton.tonalIcon(
                    onPressed: onTap,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.cardBg,
                      foregroundColor: condition.color,
                      side: BorderSide(color: condition.border),
                      minimumSize: Size(0, compact ? 36 : 44),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: compact ? AppType.caption : AppType.button,
                    ),
                    icon: const Icon(Icons.notifications_outlined, size: 18),
                    label: Text('처리할 알림 $count건'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderMetric extends StatelessWidget {
  const _HeaderMetric(this.label, this.value);
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      style: AppType.button.copyWith(color: AppColors.sidebarText),
      children: [
        TextSpan(text: '$label '),
        TextSpan(
          text: '$value명',
          style: AppType.loud.copyWith(
            color: AppColors.sidebarTextActive,
            fontFeatures: AppType.tabular,
          ),
        ),
      ],
    ),
  );
}

class _StatusFilterChip extends StatelessWidget {
  const _StatusFilterChip({
    required this.compact,
    this.status,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final BedCondition? status;
  final bool compact;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = status?.color ?? AppColors.floorBtnSelected;
    final tint = status?.tint ?? AppColors.tintSurface;
    return ChoiceChip(
      padding: compact ? const EdgeInsets.symmetric(horizontal: 3) : null,
      labelPadding: compact ? const EdgeInsets.symmetric(horizontal: 5) : null,
      avatar: compact
          ? null
          : Icon(
              status?.icon ?? Icons.grid_view_rounded,
              size: 18,
              color: color,
            ),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(status?.label ?? '전체 베드'),
          const SizedBox(width: 7),
          Text(
            '$count',
            style: TextStyle(
              color: color,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              fontFeatures: _tabular,
            ),
          ),
        ],
      ),
      labelStyle: TextStyle(
        color: color,
        fontFamily: AppType.family,
        fontWeight: FontWeight.w700,
        fontSize: 13,
      ),
      selected: selected,
      showCheckmark: false,
      backgroundColor: AppColors.cardBg,
      selectedColor: tint,
      side: BorderSide(color: selected ? color : AppColors.cardBorder),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      onSelected: (_) => onTap(),
    );
  }
}

const _cardInk = AppColors.textPrimary;
const _cardMuted = AppColors.textSecondary;
const _roomInk = AppColors.brandInk;
const _neutralTile = AppColors.subtleSurface;
const _cautionTile = AppColors.watchSurface;
const _dangerTile = AppColors.riskSurface;

double _cardSize(double compact, double full, double density) =>
    compact + (full - compact) * density;

class _BedCard extends StatelessWidget {
  const _BedCard({
    super.key,
    required this.data,
    required this.located,
    required this.onStatisticsTap,
    required this.onSettingsTap,
  });

  final DashboardBed data;
  final bool located;
  final VoidCallback onStatisticsTap;
  final VoidCallback onSettingsTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final density =
          ((constraints.maxHeight - _minCardHeight) /
                  (_maxCardHeight - _minCardHeight))
              .clamp(0.0, 1.0);
      return _buildCard(density, constraints.maxWidth);
    },
  );

  String get _room => '${data.bed.label}호';
  bool get _suspected =>
      data.status == BedCondition.danger && data.fall == VitalLevel.red;
  String get _statusLabel => switch (data.status) {
    BedCondition.danger when _suspected => '낙상 의심',
    BedCondition.caution when data.fall == VitalLevel.orange => '낙상 주의',
    _ => data.status.label,
  };

  Widget _buildCard(double density, double width) {
    double size(double compact, double full) =>
        _cardSize(compact, full, density);
    final bed = data.bed;
    final status = data.status;
    final border = switch (status) {
      BedCondition.danger when _suspected => BorderSide(
        color: AppColors.statusRed,
        width: size(12, 16),
      ),
      BedCondition.danger => BorderSide(color: status.border, width: size(4, 5)),
      BedCondition.caution => BorderSide(color: status.border, width: size(3, 4)),
      _ => BorderSide(color: AppColors.cardBorder, width: size(2, 2.5)),
    };
    final patient = bed.isVacant ? '환자 미등록' : '${bed.name} 어르신';
    return Semantics(
      container: true,
      button: true,
      label: '$_room 설정',
      value: '$patient, $_statusLabel',
      onTap: onSettingsTap,
      child: Material(
        color: AppColors.cardBg,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(size(14, 19)),
          side: border,
        ),
        // Paint the border behind the repeated warning marks.
        borderOnForeground: false,
        child: InkWell(
          onTap: onSettingsTap,
          excludeFromSemantics: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: size(13, 18),
                  // 낙상 의심 문구 위로 배지와 측정값 배경이 겹치지 않게 한다.
                  vertical: _suspected ? border.width + 1 : size(8, 13),
                ),
                child: Column(
                  children: [
                    SizedBox(
                      height: size(31, 43),
                      child: ExcludeSemantics(child: _header(density, width)),
                    ),
                    SizedBox(height: size(3, 6)),
                    Expanded(child: _vitals(density)),
                  ],
                ),
              ),
              if (_suspected) _FallMarks(thickness: border.width),
            ],
          ),
        ),
      ),
    );
  }

  Widget _vitals(double density) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: _VitalTile(
          room: _room,
          label: '심박',
          icon: 'heart',
          value: data.present ? formatBedReading(data.row!.heart) : '—',
          unit: 'BPM',
          level: data.heart,
          density: density,
          onTap: onStatisticsTap,
        ),
      ),
      SizedBox(width: _cardSize(8, 15, density)),
      Expanded(
        child: _VitalTile(
          room: _room,
          label: '호흡',
          icon: 'breath',
          value: data.present ? formatBedReading(data.row!.resp) : '—',
          unit: 'RPM',
          level: data.breath,
          density: density,
          onTap: onStatisticsTap,
        ),
      ),
    ],
  );

  Widget _header(double density, double width) {
    double size(double compact, double full) =>
        _cardSize(compact, full, density);
    final bed = data.bed;
    final demographics = [
      bed.gender,
      bed.age,
    ].where((value) => value.trim().isNotEmpty && value != '-').join(' / ');
    final name = Text(
      bed.isVacant ? '환자 미등록' : bed.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: bed.isVacant ? _cardMuted : _cardInk,
        fontSize: size(17, 23),
        fontWeight: FontWeight.w700,
        height: 1.2,
      ),
    );
    final status = data.status;
    final icon = switch (status) {
      BedCondition.danger ||
      BedCondition.caution => Icons.warning_amber_rounded,
      BedCondition.normal => Icons.check_circle_outline_rounded,
      BedCondition.absent => Icons.remove_circle_outline_rounded,
      BedCondition.pending => Icons.schedule_rounded,
      BedCondition.vacant => Icons.bed_outlined,
    };
    final ink = _suspected ? Colors.white : status.color;
    return Row(
      children: [
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: located ? _roomInk : Colors.transparent,
                    borderRadius: const BorderRadius.all(AppSpace.r8),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: located ? 5 : 0,
                      vertical: 2,
                    ),
                    child: Text(
                      _room,
                      style: TextStyle(
                        color: located ? Colors.white : _roomInk,
                        fontSize: size(20, 28),
                        fontWeight: FontWeight.w800,
                        fontFeatures: _tabular,
                        height: 1.15,
                      ),
                    ),
                  ),
                ),
                SizedBox(width: size(6, 10)),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: size(87, 126)),
                  child: bed.isVacant || demographics.isEmpty
                      ? name
                      : Tooltip(message: demographics, child: name),
                ),
                if (!bed.isVacant) ...[
                  const SizedBox(width: 4),
                  Text(
                    '어르신',
                    style: TextStyle(
                      color: _cardInk,
                      fontSize: size(12, 16),
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        SizedBox(width: size(5, 8)),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width * 0.34),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: _suspected ? AppColors.statusRed : status.tint,
                borderRadius: BorderRadius.circular(size(12, 16)),
              ),
              child: SizedBox(
                height: size(31, 43),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: size(10, 15)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, color: ink, size: size(16, 22)),
                      SizedBox(width: size(4, 6)),
                      Text(
                        _statusLabel,
                        style: TextStyle(
                          color: ink,
                          fontSize: size(15, 21),
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The badge announces the warning once. The frame is purely decorative.
class _FallMarks extends StatelessWidget {
  const _FallMarks({required this.thickness});

  final double thickness;

  @override
  Widget build(BuildContext context) {
    final mark = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        '낙상의심',
        style: TextStyle(
          color: Colors.yellow.shade100,
          fontSize: thickness * 0.85,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
    );
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Stack(
          children: [
            for (final top in [true, false])
              Positioned(
                top: top ? 0 : null,
                bottom: top ? null : 0,
                left: thickness,
                right: thickness,
                height: thickness,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [for (var i = 0; i < 3; i++) Flexible(child: mark)],
                ),
              ),
            for (final left in [true, false])
              Positioned(
                left: left ? 0 : null,
                right: left ? null : 0,
                width: thickness,
                top: thickness,
                bottom: thickness,
                child: Center(
                  child: RotatedBox(quarterTurns: left ? 3 : 1, child: mark),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _VitalTile extends StatelessWidget {
  const _VitalTile({
    required this.room,
    required this.onTap,
    required this.label,
    required this.icon,
    required this.value,
    required this.unit,
    required this.level,
    required this.density,
  });

  final String room;
  final VoidCallback onTap;
  final String label;
  final String icon;
  final String value;
  final String unit;
  final VitalLevel level;
  final double density;

  @override
  Widget build(BuildContext context) {
    double size(double compact, double full) =>
        _cardSize(compact, full, density);
    final metricLabel = [
      label,
      if (level.alertText.isNotEmpty) level.alertText,
    ].join(' ');
    final ink = switch (level) {
      VitalLevel.red => AppColors.statusRed,
      VitalLevel.orange => AppColors.statusOrange,
      _ => _cardInk,
    };
    final background = switch (level) {
      VitalLevel.red => _dangerTile,
      VitalLevel.orange => _cautionTile,
      _ => _neutralTile,
    };
    final iconSize = size(23, 32);
    final offset = iconSize / 2;
    final radius = BorderRadius.circular(size(10, 14));
    final reading = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          value,
          style: AppType.metric.copyWith(
            color: ink,
            fontSize: size(30, 42),
            height: 1.1,
          ),
        ),
        SizedBox(width: size(4, 7)),
        Text(
          unit,
          style: TextStyle(
            color: _cardInk,
            fontSize: size(12, 16),
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
      ],
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(left: offset),
          child: SizedBox(
            height: size(15, 19),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                metricLabel,
                style: TextStyle(
                  color: level.alertText.isEmpty ? _cardMuted : ink,
                  fontSize: size(13, 16),
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: Center(
            child: FittedBox(fit: BoxFit.scaleDown, child: reading),
          ),
        ),
      ],
    );
    return Semantics(
      container: true,
      button: true,
      label: '$room 기록',
      value: '$metricLabel ${value == '—' ? '미측정' : '$value $unit'}',
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        excludeFromSemantics: true,
        borderRadius: radius,
        child: ExcludeSemantics(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: EdgeInsets.only(left: offset, top: offset * 0.65),
                child: Ink(
                  decoration: BoxDecoration(
                    color: background,
                    borderRadius: radius,
                  ),
                  padding: EdgeInsets.fromLTRB(
                    size(5, 8),
                    size(3, 5),
                    size(5, 8),
                    size(4, 6),
                  ),
                  child: content,
                ),
              ),
              Align(
                alignment: Alignment.topLeft,
                child: Image.asset(
                  'assets/icons/dashboard_$icon.png',
                  width: iconSize,
                  height: iconSize,
                  color: icon == 'heart'
                      ? AppColors.riskBorder
                      : AppColors.floorBtnSelected,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
