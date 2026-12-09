import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/bed.dart';
import '../models/vital_level.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';
import 'alert_side_panel.dart';
import 'dashboard_bed.dart';
import 'dashboard_toolbar.dart';
import 'firmware_rollout_dialog.dart';
import 'global_settings_dialog.dart';
import 'record_page.dart';
import 'registration_dialog.dart';
import 'statistics_page.dart';

const _dashboardInset = 16.0;
const _cardGap = 12.0;
const _cardColumns = 4;
const _maxCardRows = 3;
const _pageCapacity = _cardColumns * _maxCardRows;
const _minCardHeight = 124.0;
const _maxCardHeight = 200.0;
const _paginationHeight = 58.0;
const _tabular = [FontFeature.tabularFigures()];

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  final _locatedCard = GlobalKey();
  String? _locatedBed;
  AlertPanelTab? _alertTab;
  int _floor = 0;
  int _page = 0;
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

  List<List<DashboardBed>> _bedPages(Iterable<DashboardBed> beds) {
    final byFloor = <int, List<DashboardBed>>{};
    for (final bed in beds.where(_matchesStatus)) {
      byFloor.putIfAbsent(bed.bed.floor, () => []).add(bed);
    }
    final floors = byFloor.keys.toList()..sort();
    return [
      for (final floor in floors)
        for (
          var start = 0;
          start < byFloor[floor]!.length;
          start += _pageCapacity
        )
          byFloor[floor]!.skip(start).take(_pageCapacity).toList(),
    ];
  }

  void _locateBed(Bed bed) {
    final controller = context.read<DashboardController>();
    setState(() {
      _alertTab = null;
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

  void _showAlerts(AlertPanelTab tab) => setState(() => _alertTab = tab);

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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final c = context.watch<DashboardController>();
      final alerts =
          [
              for (final b in c.allBeds)
                DashboardBed(b, c.vitalFor(b), c.settings),
            ].where(c.visibleAlert).toList()
            ..sort((a, b) => a.status.index.compareTo(b.status.index));
      DashboardBed? featured = alerts.firstOrNull;
      if (featured != null) {
        final candidates = {
          for (final r in alerts.where((r) => r.status == featured!.status))
            c.alertKey(r.bed): r,
        };
        for (final entry in c.alertJournal.reversed) {
          final r = candidates[entry['key']];
          if (r != null &&
              (entry.containsKey('signal') || entry['action'] == '재확인')) {
            featured = r;
            break;
          }
        }
      }
      final wide = constraints.maxWidth >= 1250;
      final tab = _alertTab;
      final panel = tab == null
          ? null
          : AlertSidePanel(
              controller: c,
              readings: alerts,
              tab: tab,
              onTabChanged: _showAlerts,
              onClose: () => setState(() => _alertTab = null),
              onLocate: _locateBed,
            );
      return Stack(
        children: [
          Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (ctx, box) => _buildDashboard(ctx, box, featured),
                ),
              ),
              if (panel != null && wide)
                SizedBox(width: 360, child: panel)
              else if (panel == null)
                Align(
                  alignment: Alignment.centerRight,
                  child: Material(
                    color: Colors.white,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: '알림창 열기',
                          onPressed: () => _showAlerts(AlertPanelTab.pending),
                          icon: const Icon(Icons.notifications_outlined),
                        ),
                        const Text('알림'),
                        Text('${alerts.length}'),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (panel != null && !wide)
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              width: constraints.maxWidth.clamp(0, 360).toDouble(),
              child: panel,
            ),
        ],
      );
    },
  );

  Widget _buildDashboard(
    BuildContext context,
    BoxConstraints constraints,
    DashboardBed? featured,
  ) {
    final width = constraints.maxWidth - 2 * _dashboardInset;
    final compactHeader = width < 1000 || constraints.maxHeight < 840;
    final controller = context.watch<DashboardController>();
    final all = controller.allBeds
        .map(
          (bed) =>
              DashboardBed(bed, controller.vitalFor(bed), controller.settings),
        )
        .toList();
    final beds = _floor == 0
        ? all
        : all.where((item) => item.bed.floor == _floor).toList();
    final counts = {for (final status in BedCondition.values) status: 0};
    for (final bed in beds) {
      counts.update(bed.status, (count) => count + 1);
    }
    final bedPages = _bedPages(beds);
    final pages = bedPages.length;
    final cardWidth = ((width - _cardGap * (_cardColumns - 1)) / _cardColumns)
        .clamp(0.0, double.infinity);
    final page = _page.clamp(0, pages > 0 ? pages - 1 : 0);
    final patients = beds.length - counts[BedCondition.vacant]!;
    final absent = counts[BedCondition.absent]!;
    final pending = counts[BedCondition.pending]!;
    final visible = pages == 0 ? const <DashboardBed>[] : bedPages[page];

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            _dashboardInset,
            _dashboardInset,
            _dashboardInset,
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DashboardToolbar(
                  onAlerts: () => _showAlerts(AlertPanelTab.history),
                  onSettings: () => showGlobalSettings(context, controller),
                  onFirmwareUpdate: () =>
                      showFirmwareRolloutDialog(context, controller),
                ),
                SizedBox(height: compactHeader ? 7 : 14),
                _DashboardHeader(
                  alert: featured,
                  onAlert: () => _showAlerts(AlertPanelTab.pending),
                  compact: compactHeader,
                  scope: _floor == 0 ? '전체 층' : '$_floor층',
                  patients: patients,
                  present: patients - pending - absent,
                  absent: absent,
                  pending: pending,
                ),
                SizedBox(height: compactHeader ? 7 : 14),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    for (final floor in [0, ...controller.floors])
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(54, 38),
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          backgroundColor: floor == _floor
                              ? AppColors.floorBtnSelected
                              : const Color(0xFFE1EAFB),
                          foregroundColor: floor == _floor
                              ? Colors.white
                              : AppColors.floorBtnSelected,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          textStyle: const TextStyle(
                            fontFamily: 'NotoSansKR',
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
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
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _StatusFilterChip(
                      compact: width < 900,
                      count: beds.length,
                      selected: _statusFilter == null,
                      onTap: () => _selectStatus(null),
                    ),
                    for (final status in BedCondition.values)
                      _StatusFilterChip(
                        compact: width < 900,
                        status: status,
                        count: counts[status]!,
                        selected: _statusFilter == status,
                        onTap: () => _selectStatus(status),
                      ),
                  ],
                ),
                SizedBox(height: compactHeader ? 7 : 14),
              ],
            ),
          ),
        ),
        SliverLayoutBuilder(
          builder: (context, constraints) {
            final cardHeight =
                ((constraints.viewportMainAxisExtent -
                            constraints.precedingScrollExtent -
                            (pages > 1 ? _paginationHeight : 0) -
                            _dashboardInset -
                            _cardGap * (_maxCardRows - 1)) /
                        _maxCardRows)
                    .clamp(_minCardHeight, _maxCardHeight);
            return SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                _dashboardInset,
                0,
                _dashboardInset,
                _dashboardInset,
              ),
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
                        spacing: _cardGap,
                        runSpacing: _cardGap,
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
    required this.scope,
    required this.alert,
    required this.onAlert,
    required this.patients,
    required this.present,
    required this.absent,
    required this.pending,
  });

  final bool compact;
  final String scope;
  final DashboardBed? alert;
  final VoidCallback onAlert;
  final int patients;
  final int present;
  final int absent;
  final int pending;

  @override
  Widget build(BuildContext context) {
    final inlineTitle =
        alert == null && compact && MediaQuery.sizeOf(context).width >= 1000;
    final title = Flex(
      direction: inlineTitle ? Axis.horizontal : Axis.vertical,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: inlineTitle
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      spacing: inlineTitle ? 14 : 3,
      children: [
        Text(
          context.select((DashboardController c) => c.settings.hospitalName),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 22,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          '$scope · ${context.select((DashboardController c) => c.isLive) ? '실시간 레이더' : '저장 기록 재생'}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
    final summary = (compact || alert != null)
        ? Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final label in [
                '등록 $patients명',
                '재실 $present명',
                '부재 $absent명',
                '측정 대기 $pending명',
              ])
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          )
        : Wrap(
            spacing: 20,
            runSpacing: 12,
            children: [
              _HeaderMetric(Icons.groups_rounded, '등록 환자', '$patients명'),
              _HeaderMetric(Icons.person_rounded, '재실', '$present명'),
              _HeaderMetric(Icons.person_off_rounded, '부재', '$absent명'),
              _HeaderMetric(Icons.sensors_rounded, '측정 대기', '$pending명'),
            ],
          );
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 20,
        vertical: compact ? 8 : 15,
      ),
      decoration: BoxDecoration(
        color: AppColors.sidebarActiveBg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: alert == null
          ? Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 24,
              runSpacing: 12,
              children: [title, summary],
            )
          : Row(
              children: [
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: title),
                ),
                Flexible(
                  child: Center(
                    child: _HeaderAlert(reading: alert!, onTap: onAlert),
                  ),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: summary,
                  ),
                ),
              ],
            ),
    );
  }
}

class _HeaderAlert extends StatelessWidget {
  const _HeaderAlert({required this.reading, required this.onTap});
  final DashboardBed reading;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final danger = reading.status == BedCondition.danger;
    final level = danger ? VitalLevel.red : VitalLevel.orange;
    final metrics = [
      if (reading.fall == level) '낙상',
      if (reading.heart == level) '심박',
      if (reading.breath == level) '호흡',
    ];
    final message = metrics.isEmpty
        ? '${reading.bed.label}호 재확인!'
        : '${reading.bed.label}호 ${metrics.join("·")} ${reading.status.label}!';
    return Semantics(
      liveRegion: true,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          backgroundColor: danger
              ? const Color(0xFF941E35)
              : const Color(0xFFFFE3A3),
          foregroundColor: danger ? Colors.white : const Color(0xFF663600),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            message,
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
          ),
        ),
      ),
    );
  }
}

class _HeaderMetric extends StatelessWidget {
  const _HeaderMetric(this.icon, this.label, this.value);

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: .16),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: Colors.white, size: 21),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
            Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
                fontFeatures: _tabular,
              ),
            ),
          ],
        ),
      ],
    );
  }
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
    final tint = status?.tint ?? const Color(0xFFE3ECFF);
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
        fontFamily: 'NotoSansKR',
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

const _cardInk = Color(0xFF16243B);
const _cardMuted = Color(0xFF435870);
const _roomInk = Color(0xFF173B80);
const _roomTint = Color(0xFFDBE7FA);
const _neutralTile = Color(0xFFE9EEF6);
const _normalTile = Color(0xFFDDF2EB);
const _cautionTile = Color(0xFFFCDB8B);
const _dangerTile = Color(0xFFF8BEC8);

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
      return _buildCard(density);
    },
  );

  Widget _buildCard(double density) {
    double size(double compact, double full) =>
        _cardSize(compact, full, density);
    final bed = data.bed;
    final status = data.status;
    final (
      statusLabel,
      statusInk,
      statusFill,
      edge,
      edgeWidth,
      statusIcon,
    ) = switch (status) {
      BedCondition.danger => (
        '위험',
        const Color(0xFF88172A),
        const Color(0xFFF9C2CC),
        const Color(0xFF9D2033),
        3.5,
        'alert',
      ),
      BedCondition.caution => (
        '주의',
        const Color(0xFF754100),
        const Color(0xFFFFE4A4),
        const Color(0xFFDFA744),
        3.0,
        'alert',
      ),
      BedCondition.normal => (
        '정상',
        const Color(0xFF175B46),
        const Color(0xFFE4F4EB),
        const Color(0xFFA5DCC4),
        3.0,
        'check',
      ),
      BedCondition.absent => (
        '부재',
        const Color(0xFF4A5874),
        const Color(0xFFE6ECF6),
        const Color(0xFF95A6BF),
        2.5,
        'empty',
      ),
      BedCondition.pending => (
        '측정 대기',
        status.color,
        status.tint,
        const Color(0xFFADC4D8),
        1.8,
        'empty',
      ),
      BedCondition.vacant => (
        '빈 공간',
        const Color(0xFF435772),
        const Color(0xFFF0F3F8),
        const Color(0xFFA5B5CE),
        1.8,
        'empty',
      ),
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
        fontSize: size(16, 21),
        fontWeight: FontWeight.w700,
        height: 1.15,
      ),
    );
    final (fall, fallColor, fallBackground) = switch (data.fall) {
      VitalLevel.red => ('낙상 위험', const Color(0xFF88172A), _dangerTile),
      VitalLevel.orange => ('낙상 주의', const Color(0xFF754100), _cautionTile),
      VitalLevel.green => ('낙상 없음', _cardMuted, Colors.transparent),
      _ => ('낙상 미측정', _cardMuted, Colors.transparent),
    };
    final roomLabel = '${bed.label}호';

    return Material(
      color: AppColors.cardBg,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(size(10, 13)),
        side: BorderSide(color: edge, width: edgeWidth),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          size(7, 14),
          size(4, 11),
          size(7, 14),
          size(4, 7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: size(30, 44),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Tooltip(
                      message: '${bed.label} 베드 통계',
                      child: TextButton(
                        onPressed: onStatisticsTap,
                        style: TextButton.styleFrom(
                          foregroundColor: located ? Colors.white : _roomInk,
                          backgroundColor: located ? _roomInk : _roomTint,
                          minimumSize: Size(size(100, 126), size(30, 44)),
                          padding: EdgeInsets.symmetric(
                            horizontal: size(6, 10),
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.standard,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(size(6, 9)),
                          ),
                          alignment: Alignment.centerLeft,
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            roomLabel,
                            style: TextStyle(
                              fontSize: size(20, 27),
                              fontWeight: FontWeight.w800,
                              height: 1.12,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: size(5, 8)),
                  IconButton(
                    tooltip: '${bed.label} 호실 설정',
                    onPressed: onSettingsTap,
                    style: IconButton.styleFrom(
                      backgroundColor: _neutralTile,
                      fixedSize: Size.square(size(30, 44)),
                      minimumSize: Size.square(size(30, 44)),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.standard,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(size(6, 9)),
                      ),
                    ),
                    icon: _CardIcon('settings', size(18, 22), _cardMuted),
                  ),
                ],
              ),
            ),
            SizedBox(height: size(2, 9)),
            SizedBox(
              height: size(19, 26),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: bed.isVacant || demographics.isEmpty
                        ? name
                        : Tooltip(message: demographics, child: name),
                  ),
                  SizedBox(width: size(3, 5)),
                  Expanded(
                    flex: 2,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: statusFill,
                          borderRadius: BorderRadius.circular(size(10, 13)),
                        ),
                        child: SizedBox(
                          height: size(19, 26),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: size(5, 8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _CardIcon(statusIcon, size(13, 16), statusInk),
                                SizedBox(width: size(3, 4)),
                                Text(
                                  statusLabel,
                                  style: TextStyle(
                                    color: statusInk,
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
            SizedBox(height: size(3, 7)),
            SizedBox(
              height: size(43, 69),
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
                      normal: status == BedCondition.normal,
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
                      normal: status == BedCondition.normal,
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
    required this.normal,
    required this.density,
  });

  final String label;
  final String icon;
  final String value;
  final String unit;
  final VitalLevel level;
  final bool normal;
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
      VitalLevel.red => const Color(0xFF81182A),
      VitalLevel.orange => const Color(0xFF694000),
      _ => _cardInk,
    };
    final background = switch (level) {
      VitalLevel.red => _dangerTile,
      VitalLevel.orange => _cautionTile,
      VitalLevel.green when normal => _normalTile,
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
                            fontSize: size(23, 34),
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
