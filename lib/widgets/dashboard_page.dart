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
const _roomTint = AppColors.tintSurface;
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
      return _buildCard(density, constraints.maxWidth >= 390);
    },
  );

  Widget _buildCard(double density, bool inlineIdentity) {
    double size(double compact, double full) =>
        _cardSize(compact, full, density);
    final bed = data.bed;
    final status = data.status;
    final statusLabel = status == BedCondition.vacant ? '빈 공간' : status.label;
    final statusIcon = switch (status) {
      BedCondition.danger || BedCondition.caution => 'alert',
      BedCondition.normal => 'check',
      _ => 'empty',
    };
    final edgeWidth = switch (status) {
      BedCondition.danger => 3.0,
      BedCondition.caution => 2.0,
      _ => 1.0,
    };
    final patientName = bed.isVacant ? '환자 미등록' : bed.name;
    final demographics = [
      bed.gender,
      bed.age,
    ].where((value) => value.trim().isNotEmpty && value != '-').join(' / ');
    final name = Text(
      patientName,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: _cardInk,
        fontSize: inlineIdentity ? 16 : size(16, 20),
        fontWeight: FontWeight.w700,
        height: 1.15,
      ),
    );
    final (fall, fallColor, fallBackground) = switch (data.fall) {
      VitalLevel.red => ('낙상 의심', AppColors.statusRed, _dangerTile),
      VitalLevel.orange => ('낙상 주의', AppColors.statusOrange, _cautionTile),
      VitalLevel.green => ('낙상 없음', _cardMuted, Colors.transparent),
      _ => ('낙상 미측정', _cardMuted, Colors.transparent),
    };
    final roomLabel = '${bed.label}호';

    final nameLabel = bed.isVacant || demographics.isEmpty
        ? name
        : Tooltip(message: demographics, child: name);
    final statusBadge = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: status.tint,
          borderRadius: const BorderRadius.all(AppSpace.r8),
        ),
        child: SizedBox(
          height: size(21, 30),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: size(5, 12)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _CardIcon(statusIcon, size(13, 16), status.color),
                const SizedBox(width: AppSpace.x4),
                Text(
                  statusLabel,
                  style: AppType.caption.copyWith(color: status.color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final roomButton = Tooltip(
      message: '${bed.label} 베드 통계',
      child: TextButton(
        onPressed: onStatisticsTap,
        style: TextButton.styleFrom(
          foregroundColor: located ? Colors.white : _roomInk,
          backgroundColor: located ? _roomInk : _roomTint,
          minimumSize: Size(0, size(30, 44)),
          padding: EdgeInsets.symmetric(horizontal: size(6, 10)),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            roomLabel,
            style: TextStyle(
              fontSize: size(20, 30),
              fontWeight: FontWeight.w800,
              fontFeatures: _tabular,
              height: 1.12,
            ),
          ),
        ),
      ),
    );
    final settings = IconButton(
      tooltip: '${bed.label} 호실 설정',
      onPressed: onSettingsTap,
      style: IconButton.styleFrom(
        backgroundColor: _neutralTile,
        fixedSize: Size.square(size(30, 40)),
        minimumSize: Size.square(size(30, 40)),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
      ),
      icon: _CardIcon('settings', size(18, 20), _cardMuted),
    );

    return Material(
      color: status == BedCondition.danger
          ? AppColors.riskSurface
          : AppColors.cardBg,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(AppSpace.r12),
        side: BorderSide(color: status.border, width: edgeWidth),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          size(7, 12),
          size(4, 8),
          size(7, 12),
          size(4, 8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: size(30, 44),
              child: Row(
                children: [
                  if (inlineIdentity)
                    roomButton
                  else
                    Flexible(child: roomButton),
                  const SizedBox(width: AppSpace.x8),
                  if (inlineIdentity) ...[
                    Expanded(child: nameLabel),
                    const SizedBox(width: AppSpace.x8),
                    statusBadge,
                    const SizedBox(width: AppSpace.x8),
                  ] else ...[
                    // Narrow cards: the status sits beside the gear, not under it.
                    const Spacer(),
                    Flexible(child: statusBadge),
                    const SizedBox(width: AppSpace.x8),
                  ],
                  settings,
                ],
              ),
            ),
            SizedBox(height: size(2, 8)),
            if (!inlineIdentity)
              SizedBox(
                height: size(19, 23),
                child: Align(alignment: Alignment.centerLeft, child: nameLabel),
              ),
            SizedBox(height: size(3, 7)),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _VitalTile(
                      label: '심박',
                      icon: 'heart',
                      value: data.present
                          ? formatBedReading(data.row!.heart)
                          : '—',
                      unit: 'BPM',
                      level: data.heart,
                      density: density,
                    ),
                  ),
                  SizedBox(width: size(5, 8)),
                  Expanded(
                    child: _VitalTile(
                      label: '호흡',
                      icon: 'breath',
                      value: data.present
                          ? formatBedReading(data.row!.resp)
                          : '—',
                      unit: 'RPM',
                      level: data.breath,
                      density: density,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: size(2, 5)),
            SizedBox(
              height: size(17, 21),
              child: Align(
                alignment: Alignment.centerLeft,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: fallBackground,
                    borderRadius: BorderRadius.circular(size(5, 8)),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: size(2, 2)),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _CardIcon('fall', size(14, 16), fallColor),
                          SizedBox(width: size(4, 6)),
                          Text(
                            fall,
                            style: TextStyle(
                              color: fallColor,
                              fontSize: size(13, 16),
                              fontWeight: FontWeight.w700,
                              height: 1.1,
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
        ),
      ),
    );
  }
}

class _VitalTile extends StatelessWidget {
  const _VitalTile({
    required this.label,
    required this.icon,
    required this.value,
    required this.unit,
    required this.level,
    required this.density,
  });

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
    return Semantics(
      label: '$metricLabel ${value == '—' ? '미측정' : '$value $unit'}',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(size(4, 9)),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            size(5, 12),
            size(2, 8),
            size(4, 9),
            size(2, 6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: size(14, 18),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _CardIcon(icon, size(14, 18), ink),
                      SizedBox(width: size(3, 5)),
                      Text(
                        metricLabel,
                        style: TextStyle(
                          color: ink,
                          fontSize: size(13, 16),
                          fontWeight: FontWeight.w700,
                          height: 1.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.bottomLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          value,
                          style: TextStyle(
                            color: ink,
                            fontSize: size(23, AppType.metric.fontSize!),
                            fontWeight: FontWeight.w800,
                            fontFeatures: _tabular,
                            height: 1.12,
                          ),
                        ),
                        SizedBox(width: size(2, 4)),
                        Text(
                          unit,
                          style: TextStyle(
                            color: _cardMuted,
                            fontSize: size(10, 13),
                            fontWeight: FontWeight.w700,
                            height: 1.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardIcon extends StatelessWidget {
  const _CardIcon(this.asset, this.size, [this.color = _cardInk]);

  final String asset;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/icons/dashboard_$asset.png',
    width: size,
    height: size,
    color: color,
    excludeFromSemantics: true,
  );
}
