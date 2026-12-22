import 'dart:async';

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'dashboard_bed.dart';

enum _Filter { floor, status }

class DashboardFilters extends StatefulWidget {
  const DashboardFilters({
    super.key,
    required this.compact,
    required this.floors,
    required this.floor,
    required this.status,
    required this.total,
    required this.counts,
    required this.onFloor,
    required this.onStatus,
  });

  final bool compact;
  final List<int> floors;
  final int floor, total;
  final BedCondition? status;
  final Map<BedCondition, int> counts;
  final ValueChanged<int> onFloor;
  final ValueChanged<BedCondition?> onStatus;

  @override
  State<DashboardFilters> createState() => _DashboardFiltersState();
}

class _DashboardFiltersState extends State<DashboardFilters> {
  _Filter? _open;
  Timer? _closeTimer;
  LocalHistoryEntry? _entry;

  void _show(_Filter filter) {
    _closeTimer?.cancel();
    if (_open == filter) return;
    if (_entry == null) {
      _entry = LocalHistoryEntry(
        impliesAppBarDismissal: false,
        onRemove: () {
          _closeTimer?.cancel();
          _entry = null;
          if (_open != null) setState(() => _open = null);
        },
      );
      ModalRoute.of(context)!.addLocalHistoryEntry(_entry!);
    }
    setState(() => _open = filter);
  }

  void _close() => _entry?.remove();

  @override
  void dispose() {
    _closeTimer?.cancel();
    _open = null;
    _close();
    super.dispose();
  }

  String _floorLabel(int floor) => floor == 0 ? '전체회전' : '$floor층';

  Widget _floor(int floor, {bool trigger = false}) => _FilterPill(
    compact: widget.compact,
    label: _floorLabel(floor),
    selected: floor == widget.floor,
    expanded: trigger ? _open == _Filter.floor : null,
    onPressed: trigger
        ? () => _show(_Filter.floor)
        : () {
            _close();
            widget.onFloor(floor);
          },
  );

  Widget _status(BedCondition? status, {bool trigger = false}) => _FilterPill(
    compact: widget.compact,
    label: status?.label ?? '전체 베드',
    status: status,
    count: status == null ? widget.total : widget.counts[status]!,
    selected: status == widget.status,
    expanded: trigger ? _open == _Filter.status : null,
    onPressed: trigger
        ? () => _show(_Filter.status)
        : () {
            _close();
            widget.onStatus(status);
          },
  );

  Widget _selector(_Filter filter, Widget button, List<Widget> options) {
    final expanded = _open == filter;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Only actual pointer movement opens a selector. The status button
        // can slide under a stationary pointer as the floor list closes.
        MouseRegion(onHover: (_) => _show(filter), child: button),
        IgnorePointer(
          ignoring: !expanded,
          child: ExcludeFocus(
            excluding: !expanded,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => SizeTransition(
                axis: Axis.horizontal,
                alignment: Alignment.centerLeft,
                sizeFactor: animation,
                child: child,
              ),
              child: expanded
                  ? Padding(
                      padding: const EdgeInsets.only(left: AppSpace.x8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: AppSpace.x8,
                        children: [
                          const SizedBox(
                            width: 1,
                            height: 22,
                            child: ColoredBox(color: AppColors.strongBorder),
                          ),
                          ...options,
                        ],
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: TapRegion(
        onTapOutside: (_) => _close(),
        child: MouseRegion(
          onEnter: (_) => _closeTimer?.cancel(),
          onExit: (_) {
            _closeTimer?.cancel();
            _closeTimer = Timer(const Duration(milliseconds: 300), _close);
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpace.x8,
            children: [
              _selector(_Filter.floor, _floor(widget.floor, trigger: true), [
                for (final floor in [0, ...widget.floors]) _floor(floor),
              ]),
              _selector(_Filter.status, _status(widget.status, trigger: true), [
                _status(null),
                for (final status in BedCondition.values) _status(status),
              ]),
            ],
          ),
        ),
      ),
    ),
  );
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.compact,
    required this.label,
    required this.selected,
    required this.expanded,
    required this.onPressed,
    this.status,
    this.count,
  });

  final bool compact, selected;
  final String label;
  final bool? expanded;
  final VoidCallback onPressed;
  final BedCondition? status;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final color = status?.color ?? AppColors.floorBtnSelected;
    final floor = count == null;
    final solid = floor && expanded != null;
    final ink = solid ? Colors.white : color;
    return Semantics(
      expanded: expanded,
      selected: expanded == null ? selected : null,
      child: FilledButton(
        style: FilledButton.styleFrom(
          shape: const StadiumBorder(),
          minimumSize: Size(54, compact ? 36 : 44),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? AppSpace.x12 : AppSpace.x16,
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: compact ? AppType.caption : AppType.button,
          foregroundColor: ink,
          backgroundColor: solid
              ? color
              : selected
              ? status?.tint ?? AppColors.tintSurface
              : AppColors.cardBg,
          side: BorderSide(color: selected ? color : AppColors.strongBorder),
        ),
        onPressed: onPressed,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            if (selected && expanded == null)
              Icon(Icons.check_rounded, size: 18, color: ink)
            else if (!floor && (!compact || expanded != null))
              Icon(
                status?.icon ?? Icons.grid_view_rounded,
                size: 18,
                color: ink,
              ),
            Text(label),
            if (count != null)
              Text(
                '$count',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  fontFeatures: AppType.tabular,
                ),
              ),
            if (expanded != null)
              Icon(
                expanded! ? Icons.chevron_left : Icons.chevron_right,
                size: 18,
                color: ink,
              ),
          ],
        ),
      ),
    );
  }
}
