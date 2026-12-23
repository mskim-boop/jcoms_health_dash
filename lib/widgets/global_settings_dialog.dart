import 'dart:math' as math;

import 'package:flutter/foundation.dart';
// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/monitor_settings.dart';
import '../models/heart_correction.dart';
import '../services/hub_access.dart';
import '../services/hub_client.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';
import 'dashboard_update_dialog.dart';
import 'engine_update_card.dart';
import 'firmware_rollout_dialog.dart';
import 'heart_correction_slider.dart';
import 'module_hub_address_dialog.dart';
import 'module_wifi_dialog.dart';
import 'settings_range_slider.dart';

Future<void> showGlobalSettings(
  BuildContext context,
  DashboardController controller, {
  FirmwareFilePicker? pickFirmwareFile,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _GlobalSettings(
      controller: controller,
      pickFirmwareFile: pickFirmwareFile,
    ),
    barrierColor: AppColors.modalVeil.withValues(alpha: .55),
  );
  if (context.mounted && saved == true) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        width: 260,
        content: Text('전체 설정을 저장했습니다.'),
      ),
    );
  }
}

String _number(double value) => value == value.truncateToDouble()
    ? value.toStringAsFixed(0)
    : value.toString();

class _FloorDraft {
  _FloorDraft(this.floor, this.original)
    : names = original.keys.toList()..sort(),
      count = original.length.toString(),
      beds = {
        for (final room in original.entries)
          room.key: room.value.length.toString(),
      };

  final int floor;
  final RoomLayout original;
  final List<String> names;
  final Map<String, String> beds;
  String count;
  String bulk = '';
  int bulkVersion = 0;
  bool get hasChanges {
    if (roomCount != original.length) return true;
    return visibleRooms.any((room) => bedCount(room) != original[room]?.length);
  }

  int? get roomCount {
    final n = int.tryParse(count);
    return n != null && n >= 0 && n <= math.max(99, original.length) ? n : null;
  }

  void updateCount(String value) {
    count = value;

    final n = roomCount;
    if (n == null || names.length >= n) return;
    // Append higher conventional room numbers first, keeping existing room identities.
    final last =
        names
            .map(int.tryParse)
            .whereType<int>()
            .where((n) => n ~/ 100 == floor)
            .fold(floor * 100, math.max) %
        100;
    for (final i in [
      ...List.generate(99 - last, (i) => last + i + 1),
      ...List.generate(last, (i) => i + 1),
    ]) {
      if (names.length >= n) break;
      final room = '$floor${i.toString().padLeft(2, '0')}';
      if (beds.containsKey(room)) continue;
      names.add(room);
      beds[room] = '1';
    }
  }

  Iterable<String> get visibleRooms => names.take(roomCount ?? 0);

  int? bedCount(String name) {
    final n = int.tryParse(beds[name] ?? '');
    return n != null &&
            n >= 0 &&
            n <= math.max(999, original[name]?.length ?? 0)
        ? n
        : null;
  }

  RoomLayout buildLayout() {
    if (roomCount == null) {
      throw FormatException(
        '$floor층 호실 수를 0~${math.max(99, original.length)} 사이의 정수로 입력해 주세요.',
      );
    }
    final result = <String, List<int>>{};
    for (final room in visibleRooms) {
      final n = bedCount(room);
      if (n == null) {
        throw FormatException(
          '$room호 침대 수를 0~${math.max(999, original[room]?.length ?? 0)} 사이의 정수로 입력해 주세요.',
        );
      }
      final before = original[room] ?? const <int>[];
      final numbers = before.take(n).toList();
      final last = numbers.isEmpty ? 0 : numbers.last;
      numbers.addAll(List.generate(n - numbers.length, (i) => last + i + 1));
      result[room] = numbers;
    }
    return result;
  }
}

enum _Section {
  hospital(
    '병원·병상',
    '병원 정보 및 병상 구성',
    '병원 이름과 층별 호실·침대를 설정합니다.',
    Icons.local_hospital_outlined,
  ),
  alert(
    '경보 기준',
    '심박·호흡 범위 및 낙상 민감도',
    '심박·호흡 범위는 모든 층의 카드와 알림, 알림 이력에 적용합니다. 낙상 민감도는 허브 전체에 적용합니다.',
    Icons.monitor_heart_outlined,
  ),
  hub('허브 연결', '실시간 데이터 연결', '대시보드의 데이터 출처와 허브 접속 정보를 설정합니다.', Icons.sensors),
  modules(
    '모듈',
    '모듈 기본 설정',
    '허브에 등록된 레이더 모듈의 연결 정보를 관리합니다.',
    Icons.router_outlined,
  ),
  update(
    '업데이트',
    '프로그램, 펌웨어 및 엔진 업데이트',
    '대시보드, 레이더 모듈 및 엔진의 업데이트를 관리합니다.',
    Icons.system_update_alt_rounded,
  );

  const _Section(this.label, this.title, this.description, this.icon);
  final String label;
  final String title;
  final String description;
  final IconData icon;
}

class _GlobalSettings extends StatefulWidget {
  const _GlobalSettings({required this.controller, this.pickFirmwareFile});
  final DashboardController controller;
  final FirmwareFilePicker? pickFirmwareFile;

  @override
  State<_GlobalSettings> createState() => _GlobalSettingsState();
}

enum _UpdateTab {
  dashboard('대시보드', Icons.desktop_windows_outlined),
  engine('레이더 엔진', Icons.memory_outlined),
  firmware('모듈 펌웨어', Icons.router_outlined);

  const _UpdateTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

typedef _UpdateSummary = ({String status, String detail, Color ink});

class _GlobalSettingsState extends State<_GlobalSettings> {
  late final _initial = widget.controller.settings;
  _Section _section = _Section.hospital;
  _Section? _errorSection;
  final _firmwareActivity = ValueNotifier<FirmwareActivity>((
    running: false,
    busy: false,
    checked: false,
    hasError: false,
    rollout: null,
  ));
  final _engineActivity = ValueNotifier<EngineActivity>((
    info: null,
    checked: false,
    hasError: false,
  ));
  _UpdateTab _updateTab = _UpdateTab.dashboard;
  final _updateTabFocus = {
    for (final tab in _UpdateTab.values) tab: FocusNode(debugLabel: tab.label),
  };
  bool _openedUpdates = false;
  bool _initialTabPending = false;
  bool _wasFirmwareRunning = false;
  bool _wasEngineActive = false;
  bool _confirmingClose = false;
  late final _lastValidRanges = [_initial.heart, _initial.breath];
  late final _rangeFields = [
    for (final range in _lastValidRanges)
      [
        for (final value in range.boundaries)
          TextEditingController(text: _number(value)),
      ],
  ];
  late final _floors = {
    for (final floor in widget.controller.floors)
      floor: _FloorDraft(floor, widget.controller.roomsForFloor(floor)),
  };
  late int _floor = _floors.values
      .firstWhere(
        (f) => f.original.isNotEmpty,
        orElse: () => _floors.values.first,
      )
      .floor;
  bool _saving = false;
  String? _error;
  int? _initialFallLevel;
  int? _fallLevel;
  String? _fallMessage;
  bool _fallLoadFailed = false;
  bool get _fallDirty => _fallLevel != _initialFallLevel;
  late bool _live = _initial.hubUrl != null;
  late bool _autoUpdate = _initial.autoUpdate;
  late HeartCorrection _heartCorrection = _initial.heartCorrection;
  late final _hub = TextEditingController(
    text: _initial.hubUrl ?? MonitorSettings.defaultHubUrl,
  );
  late final _hubCode = TextEditingController(
    text: _initial.hubAccessCode ?? '',
  );
  bool _showCode = false;
  late final _hospital = TextEditingController(text: _initial.hospitalName);

  bool get _engineActive => switch (_engineActivity.value.info?.state) {
    'testing' || 'watching' => true,
    _ => false,
  };

  bool get _newEngine {
    final info = _engineActivity.value.info;
    final newest = info?.packages.firstOrNull;
    return newest != null && newest.version != info?.active;
  }

  _UpdateTab get _preferredUpdateTab {
    if (_firmwareActivity.value.running) return _UpdateTab.firmware;
    if (_engineActive) return _UpdateTab.engine;
    if (widget.controller.dashboardUpdate != null) return _UpdateTab.dashboard;
    if (_newEngine) return _UpdateTab.engine;
    return _UpdateTab.dashboard;
  }

  bool get _updateStatusReady =>
      !widget.controller.isLive ||
      (_firmwareActivity.value.checked && _engineActivity.value.checked);

  @override
  void initState() {
    super.initState();
    _firmwareActivity.addListener(_updateActivityChanged);
    _engineActivity.addListener(_updateActivityChanged);
    if (_initial.hubUrl == null) {
      _fallMessage = '낙상 민감도 설정은 실시간 허브 연결이 필요합니다.';
    } else {
      _loadFallLevel();
    }
  }

  Future<void> _loadFallLevel() async {
    setState(() {
      _fallMessage = '허브의 낙상 민감도를 확인 중입니다.';
      _fallLoadFailed = false;
    });
    try {
      final level = await widget.controller.fallLevel();
      if (!mounted) return;
      setState(() {
        _initialFallLevel = _fallLevel = level;
        _fallMessage = level == null
            ? '이 허브는 낙상 민감도를 지원하지 않습니다 (허브 업데이트 필요)'
            : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _fallMessage = '허브의 낙상 민감도를 확인하지 못했습니다.';
        _fallLoadFailed = true;
      });
    }
  }

  void _updateActivityChanged() {
    final firmwareRunning = _firmwareActivity.value.running;
    final engineActive = _engineActive;
    setState(() {
      if (firmwareRunning && !_wasFirmwareRunning) {
        _updateTab = _UpdateTab.firmware;
      } else if (engineActive && !_wasEngineActive && !firmwareRunning) {
        _updateTab = _UpdateTab.engine;
      } else if (_initialTabPending) {
        _updateTab = _preferredUpdateTab;
      }
      if (_updateStatusReady) _initialTabPending = false;
      _wasFirmwareRunning = firmwareRunning;
      _wasEngineActive = engineActive;
    });
  }

  @override
  void dispose() {
    _firmwareActivity.removeListener(_updateActivityChanged);
    _engineActivity.removeListener(_updateActivityChanged);
    _firmwareActivity.dispose();
    _engineActivity.dispose();
    for (final focus in _updateTabFocus.values) {
      focus.dispose();
    }
    _hub.dispose();
    _hubCode.dispose();
    _hospital.dispose();
    for (final fields in _rangeFields) {
      for (final field in fields) {
        field.dispose();
      }
    }
    super.dispose();
  }

  VitalRange? _range(int metric) {
    final v = _rangeFields[metric]
        .map((field) => double.tryParse(field.text.trim()))
        .toList();
    if (v.contains(null)) return null;
    final r = VitalRange(v[0]!, v[1]!, v[2]!, v[3]!);
    return r.isValid ? r : null;
  }

  bool get _needsHubCode => _live && _hub.text.trim().startsWith('https://');
  String? get _draftHub => _live ? _hub.text.trim() : null;
  String? get _draftCode => _needsHubCode ? _hubCode.text.trim() : null;
  bool get _hubChanged =>
      _draftHub != _initial.hubUrl ||
      (_draftCode ?? '') != (_initial.hubAccessCode ?? '');

  Set<_Section> get _dirty => {
    if (_hospital.text.trim() != _initial.hospitalName ||
        _floors.values.any((floor) => floor.hasChanges))
      _Section.hospital,
    if (!listEquals(_range(0)?.boundaries, _initial.heart.boundaries) ||
        !listEquals(_range(1)?.boundaries, _initial.breath.boundaries) ||
        _heartCorrection != _initial.heartCorrection ||
        _fallDirty)
      _Section.alert,
    if (_hubChanged) _Section.hub,
    if (_autoUpdate != _initial.autoUpdate) _Section.update,
  };

  void _showError(_Section section, String message, {int? floor}) {
    setState(() {
      _section = section;
      _errorSection = section;
      _error = message;
      if (floor != null) _floor = floor;
    });
  }

  Future<void> _save() async {
    if (_saving || _firmwareActivity.value.busy) return;
    FocusScope.of(context).unfocus();
    final heart = _range(0);
    final breath = _range(1);
    if (heart == null || breath == null) {
      _showError(
        _Section.alert,
        '${heart == null ? '심박' : '호흡'}의 낮은 쪽부터 경계값을 순서대로 입력해 주세요.',
      );
      return;
    }
    final hospital = _hospital.text.trim();
    if (hospital.isEmpty) {
      _showError(_Section.hospital, '병원 이름을 입력해 주세요.');
      return;
    }
    final hub = _draftHub;
    if (hub != null && !MonitorSettings.isValidHubUrl(hub)) {
      _showError(
        _Section.hub,
        '대시보드 허브 URL을 http://127.0.0.1:8770 또는 https://192.168.0.10:8770 형식으로 입력해 주세요.',
      );
      return;
    }
    final code = _draftCode;
    if (code != null && !HubAccess.isValidCode(code)) {
      _showError(
        _Section.hub,
        r'다른 PC의 허브에는 허브 접속 코드가 필요합니다. 허브 PC의 data\api-tls\dashboard-access-code.txt 에 있는 한 줄을 붙여 넣어 주세요.',
      );
      return;
    }
    if (_hubChanged && _fallDirty) {
      _showError(
        _Section.alert,
        '낙상 민감도는 현재 연결된 허브의 설정입니다. 허브 연결 변경 또는 낙상 민감도 변경을 먼저 저장해 주세요.',
      );
      return;
    }
    final overrides = {...widget.controller.settings.floorOverrides};
    for (final f in _floors.values.where((f) => f.hasChanges)) {
      try {
        overrides[f.floor] = f.buildLayout();
      } on FormatException catch (e) {
        _showError(_Section.hospital, e.message, floor: f.floor);
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final next = MonitorSettings(
        heart: heart,
        heartCorrection: _heartCorrection,
        breath: breath,
        floorOverrides: overrides,
        hubUrl: hub,
        hubAccessCode: code,
        hospitalName: hospital,
        layoutPresets: widget.controller.settings.layoutPresets,
        autoUpdate: _autoUpdate,
      );
      if (_fallDirty) {
        // Check local settings before applying a change to the shared hub.
        widget.controller.validateSettings(next);
        try {
          final saved = await widget.controller.setFallLevel(_fallLevel!);
          // If another settings write fails, a retry need not POST again.
          _initialFallLevel = saved;
        } catch (e) {
          if (mounted) {
            setState(() => _saving = false);
            _showError(
              _Section.alert,
              e is StateError
                  ? e.message
                  : '낙상 민감도를 저장하지 못했습니다. 허브 연결을 확인해 주세요.',
            );
          }
          return;
        }
      }
      await widget.controller.saveSettings(next);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        final message = e is StateError ? e.message : '설정을 저장하지 못했습니다. $e';
        final occupiedFloor = int.tryParse(
          RegExp(
                r'^(\d)\d+-\d+ 침상에 환자가 배정되어 있습니다\.',
              ).firstMatch(message)?.group(1) ??
              '',
        );
        setState(() => _saving = false);
        if (_floors.containsKey(occupiedFloor)) {
          _showError(_Section.hospital, message, floor: occupiedFloor);
        } else {
          _showError(_section, message);
        }
      }
    }
  }

  void _change(VoidCallback update) => setState(() {
    if (_errorSection == _section) _error = null;
    update();
  });

  void _select(_Section section) {
    if (_section == section) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _section = section;
      if (section == _Section.update && !_openedUpdates) {
        _openedUpdates = true;
        _updateTab = _preferredUpdateTab;
        _initialTabPending = !_updateStatusReady;
      }
    });
  }

  void _selectUpdateTab(_UpdateTab tab) {
    _updateTabFocus[tab]!.requestFocus();
    setState(() {
      _initialTabPending = false;
      _updateTab = tab;
    });
  }

  Future<void> _close() async {
    if (_saving || _confirmingClose || _firmwareActivity.value.busy) return;
    if (_dirty.isEmpty) {
      Navigator.of(context).pop(false);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _confirmingClose = true);
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('저장하지 않은 변경사항'),
        content: const Text('전체 설정을 닫으면 저장하지 않은 변경사항이 사라집니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('계속 편집'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('저장하지 않고 닫기'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _confirmingClose = false);
    if (discard == true) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _firmwareActivity,
    builder: (context, firmware, _) {
      final dirty = _dirty;
      final locked = _saving || firmware.busy;
      return PopScope<bool>(
        canPop: !locked && !_confirmingClose && dirty.isEmpty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _close();
        },
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
          child: Dialog(
            insetPadding: const EdgeInsets.all(AppSpace.x16),
            backgroundColor: AppColors.cardBg,
            shape: AppSpace.panelShape,
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: 1100,
              height: 960,
              child: Column(
                children: [
                  _header(locked),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _menu(dirty, firmware.running, locked),
                        Expanded(
                          child: ColoredBox(
                            color: AppColors.pageBg,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _sectionHeader(),
                                if (_errorSection == _section && _error != null)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      AppSpace.x24,
                                      0,
                                      AppSpace.x24,
                                      AppSpace.x12,
                                    ),
                                    child: Semantics(
                                      liveRegion: true,
                                      child: _notice(
                                        Icons.error_outline,
                                        _error!,
                                        error: true,
                                      ),
                                    ),
                                  ),
                                Expanded(child: _workspace()),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  _footer(dirty.length, locked),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _header(bool locked) => Container(
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: AppColors.cardBorder)),
    ),
    padding: const EdgeInsets.fromLTRB(
      AppSpace.x24,
      AppSpace.x12,
      AppSpace.x16,
      AppSpace.x12,
    ),
    child: Row(
      children: [
        _iconTile(Icons.settings_outlined),
        const SizedBox(width: AppSpace.x12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('전체 설정', style: AppType.section),
              Text('병원 및 레이더 관제 환경 관리', style: _quiet),
            ],
          ),
        ),
        IconButton(
          tooltip: '전체 설정 닫기',
          onPressed: locked ? null : _close,
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );

  Widget _menu(Set<_Section> dirty, bool firmwareRunning, bool locked) =>
      SizedBox(
        width: 246,
        child: Material(
          color: AppColors.sidebarBg,
          child: ListView(
            padding: const EdgeInsets.all(AppSpace.x12),
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpace.x12,
                  AppSpace.x8,
                  AppSpace.x12,
                  AppSpace.x8,
                ),
                child: Text(
                  '설정 메뉴',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.sidebarText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              for (final section in _Section.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.x4),
                  child: _menuItem(
                    section,
                    selected: section == _section,
                    dirty: dirty.contains(section),
                    running: section == _Section.update && firmwareRunning,
                    locked: locked,
                  ),
                ),
            ],
          ),
        ),
      );

  Widget _menuItem(
    _Section section, {
    required bool selected,
    required bool dirty,
    required bool running,
    required bool locked,
  }) => Semantics(
    selected: selected,
    child: TextButton(
      key: ValueKey('settings-menu-${section.name}'),
      onPressed: locked ? null : () => _select(section),
      style: TextButton.styleFrom(
        alignment: Alignment.centerLeft,
        foregroundColor: selected
            ? AppColors.sidebarTextActive
            : AppColors.sidebarText,
        backgroundColor: selected
            ? AppColors.sidebarActiveBg
            : Colors.transparent,
        disabledForegroundColor: AppColors.sidebarText.withValues(alpha: .65),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.x12,
          vertical: AppSpace.x8,
        ),
        minimumSize: const Size.fromHeight(46),
      ),
      child: Row(
        children: [
          Icon(section.icon, size: 20),
          const SizedBox(width: AppSpace.x8),
          Expanded(
            child: Text(section.label, style: const TextStyle(fontSize: 15)),
          ),
          if (dirty)
            Tooltip(
              message: '저장하지 않은 변경사항',
              child: Icon(
                Icons.circle,
                size: 9,
                color: AppColors.watchBorder,
                key: ValueKey('settings-dirty-${section.name}'),
              ),
            ),
          if (running)
            const Padding(
              padding: EdgeInsets.only(left: AppSpace.x4),
              child: _SettingsBadge(
                key: ValueKey('settings-firmware-running'),
                label: '진행 중',
                ink: AppColors.brandInk,
                surface: AppColors.tintSurface,
              ),
            ),
        ],
      ),
    ),
  );

  Widget _sectionHeader() => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppSpace.x24,
      AppSpace.x16,
      AppSpace.x24,
      AppSpace.x12,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_section.title, style: AppType.section),
        Text(_section.description, style: _quiet),
      ],
    ),
  );

  Widget _workspace() => AbsorbPointer(
    absorbing: _saving,
    child: Stack(
      fit: StackFit.expand,
      children: [
        if (_section != _Section.update)
          KeyedSubtree(key: ValueKey(_section), child: _sectionContent()),
        Offstage(
          key: const ValueKey('firmware-workspace'),
          offstage: _section != _Section.update,
          child: TickerMode(
            enabled: _section == _Section.update,
            child: ExcludeFocus(
              excluding: _section != _Section.update,
              child: _updateWorkspace(),
            ),
          ),
        ),
      ],
    ),
  );

  // Keep both polling panels mounted across tab and settings-section changes.
  Widget _updateWorkspace() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.x24,
          0,
          AppSpace.x24,
          AppSpace.x12,
        ),
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) => Row(
            children: [
              for (final tab in _UpdateTab.values) ...[
                if (tab != _UpdateTab.dashboard)
                  const SizedBox(width: AppSpace.x8),
                Expanded(child: _overviewTile(tab, _updateSummary(tab))),
              ],
            ],
          ),
        ),
      ),
      Expanded(
        child: Stack(
          fit: StackFit.expand,
          children: [
            _updatePanel(_UpdateTab.dashboard, _page([_programCard()])),
            _updatePanel(
              _UpdateTab.engine,
              _page([
                EngineUpdateCard(
                  controller: widget.controller,
                  visible: _section == _Section.update,
                  activity: _engineActivity,
                ),
              ]),
            ),
            _updatePanel(
              _UpdateTab.firmware,
              FirmwareRolloutPanel(
                controller: widget.controller,
                pickFile: widget.pickFirmwareFile,
                activity: _firmwareActivity,
                visible: _section == _Section.update,
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _updatePanel(_UpdateTab tab, Widget child) => Offstage(
    key: ValueKey(tab),
    offstage: _updateTab != tab,
    child: TickerMode(
      enabled: _updateTab == tab,
      child: ExcludeFocus(excluding: _updateTab != tab, child: child),
    ),
  );

  _UpdateSummary _updateSummary(_UpdateTab tab) {
    final controller = widget.controller;
    switch (tab) {
      case _UpdateTab.dashboard:
        final (status, ink) = controller.dashboardUpdate != null
            ? ('새 버전 있음', AppColors.brandInk)
            : !controller.isLive || controller.liveError != null
            ? ('허브 연결 필요', AppColors.statusGray)
            : ('최신', AppColors.statusGreen);
        return (
          status: status,
          detail: '현재 ${controller.dashboardVersion ?? '알 수 없음'}',
          ink: ink,
        );
      case _UpdateTab.engine:
        final activity = _engineActivity.value;
        final info = activity.info;
        final (status, ink) = switch (info?.state) {
          'testing' => ('시험 중', AppColors.brandInk),
          'watching' => ('적용됨 감시 중', AppColors.brandInk),
          'failed' || 'rolled back' => ('실패', AppColors.statusRed),
          'checking' => ('확인 중', AppColors.brandInk),
          _ when activity.hasError => ('확인 실패', AppColors.statusOrange),
          _ when !controller.isLive => ('허브 연결 필요', AppColors.statusGray),
          _ when !activity.checked => ('확인 중', AppColors.statusGray),
          _ when info == null => ('허브 업데이트 필요', AppColors.statusGray),
          _ when _newEngine => ('새 엔진 있음', AppColors.brandInk),
          _ => ('최신', AppColors.statusGreen),
        };
        return (
          status: status,
          detail: info == null ? '실행 버전 확인 필요' : '실행 ${info.active ?? '기본 엔진'}',
          ink: ink,
        );
      case _UpdateTab.firmware:
        final activity = _firmwareActivity.value;
        final rollout = activity.rollout;
        final (status, ink) = switch (rollout?.state) {
          'running' => (
            '진행 중 ${_settledModules(rollout!)}/${rollout.modules.length}',
            AppColors.brandInk,
          ),
          'done' => ('마지막 결과 · 완료', AppColors.statusGreen),
          'stopped' => ('마지막 결과 · 중단', AppColors.statusOrange),
          'failed' => ('마지막 결과 · 실패', AppColors.statusRed),
          _ when activity.hasError => ('확인 실패', AppColors.statusOrange),
          _ when !controller.isLive => ('허브 연결 필요', AppColors.statusGray),
          _ when !activity.checked => ('확인 중', AppColors.statusGray),
          _ => ('대기', AppColors.statusGray),
        };
        return (
          status: status,
          detail: rollout == null
              ? '등록 모듈 ${controller.modules.length}개'
              : '완료 ${rollout.count('confirmed')}/${rollout.modules.length}개',
          ink: ink,
        );
    }
  }

  int _settledModules(FirmwareRollout rollout) =>
      rollout.count('confirmed') +
      rollout.count('skipped') +
      rollout.count('failed') +
      rollout.count('rolled_back') +
      rollout.count('not_started');

  Widget _overviewTile(_UpdateTab tab, _UpdateSummary summary) {
    final selected = _updateTab == tab;
    final active = switch (tab) {
      _UpdateTab.dashboard => false,
      _UpdateTab.engine => _engineActive,
      _UpdateTab.firmware => _firmwareActivity.value.running,
    };
    return Semantics(
      container: true,
      selected: selected,
      button: true,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: selected ? AppColors.tintSurface : AppColors.cardBg,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(AppSpace.r12),
          side: BorderSide(
            color: selected || active
                ? AppColors.brandInk
                : AppColors.cardBorder,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('settings-update-overview-${tab.name}'),
          focusNode: _updateTabFocus[tab],
          focusColor: AppColors.brandInk.withValues(alpha: .16),
          onTap: () => _selectUpdateTab(tab),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.x12,
              vertical: AppSpace.x8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(tab.icon, size: 19, color: AppColors.brandInk),
                    const SizedBox(width: AppSpace.x8),
                    Expanded(
                      child: Text(
                        tab.label,
                        style: AppType.meta.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (selected)
                      const Icon(
                        Icons.check_circle,
                        size: 17,
                        color: AppColors.brandInk,
                      ),
                  ],
                ),
                Text(
                  summary.detail,
                  style: _quiet,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  summary.status,
                  style: AppType.caption.copyWith(color: summary.ink),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionContent() => switch (_section) {
    _Section.hospital => _page([
      _hospitalCard(),
      const SizedBox(height: AppSpace.x16),
      const _GroupHeading(
        title: '층별 호실·침대',
        description: '층을 선택한 뒤 호실과 침대 개수를 변경합니다.',
      ),
      ..._floorCards(),
    ]),
    _Section.alert => _page([
      _rangeCard(0, '심박', 'BPM', Icons.favorite_outline),
      const SizedBox(height: AppSpace.x12),
      _heartCorrectionCard(),
      const SizedBox(height: AppSpace.x12),
      _rangeCard(1, '호흡', 'RPM', Icons.air),
      const SizedBox(height: AppSpace.x12),
      _fallLevelCard(),
    ]),
    _Section.hub => _page([
      _connectionCard(),
      const SizedBox(height: AppSpace.x12),
      _sourceCard(),
    ]),
    _Section.modules => _page([_moduleCards()]),
    _Section.update => const SizedBox.shrink(),
  };

  Widget _page(List<Widget> children) => ListView(
    padding: const EdgeInsets.fromLTRB(
      AppSpace.x24,
      0,
      AppSpace.x24,
      AppSpace.x20,
    ),
    children: children,
  );

  Widget _footer(int dirtyCount, bool locked) => Container(
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.cardBorder)),
    ),
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpace.x24,
      vertical: AppSpace.x12,
    ),
    child: Row(
      children: [
        Icon(
          dirtyCount == 0 ? Icons.info_outline : Icons.edit_outlined,
          size: 18,
          color: dirtyCount == 0
              ? AppColors.textSecondary
              : AppColors.statusOrange,
        ),
        const SizedBox(width: AppSpace.x8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_section == _Section.update)
                const Text('업데이트는 [설정 저장]과 별개입니다.', style: _quiet)
              else if (dirtyCount == 0)
                const Text('설정값은 [설정 저장]을 눌러 적용합니다.', style: _quiet),
              if (dirtyCount != 0)
                Text(
                  '$dirtyCount개 메뉴에 저장하지 않은 변경사항이 있습니다.',
                  style: _quiet.copyWith(color: AppColors.statusOrange),
                ),
            ],
          ),
        ),
        TextButton(onPressed: locked ? null : _close, child: const Text('취소')),
        const SizedBox(width: AppSpace.x8),
        FilledButton.icon(
          onPressed: locked ? null : _save,
          icon: const Icon(Icons.check, size: 20),
          label: Text(_saving ? '저장 중' : '설정 저장'),
        ),
      ],
    ),
  );

  Widget _hospitalCard() => _Panel(
    child: Row(
      children: [
        const Icon(
          Icons.local_hospital_outlined,
          color: AppColors.floorBtnSelected,
        ),
        const SizedBox(width: 16),
        Expanded(
          child: TextField(
            key: const Key('hospital-name'),
            controller: _hospital,
            maxLength: MonitorSettings.maxHospitalName,
            decoration: const InputDecoration(
              labelText: '병원 이름',
              helperText: '대시보드 상단에 표시됩니다.',
              hintText: MonitorSettings.defaultHospitalName,
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => _change(() {}),
          ),
        ),
      ],
    ),
  );

  Widget _connectionCard() => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final live = widget.controller.isLive;
      final error = widget.controller.liveError;
      final (label, ink, surface, icon) = !live
          ? (
              '기록 재생 중',
              AppColors.statusGray,
              AppColors.awaySurface,
              Icons.play_circle_outline,
            )
          : error == null
          ? (
              '실시간 수신',
              AppColors.statusGreen,
              AppColors.okSurface,
              Icons.sensors,
            )
          : (
              '허브 연결 끊김',
              AppColors.offlineInk,
              AppColors.offlineSurface,
              Icons.sensors_off,
            );
      return _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: AppSpace.x12,
              runSpacing: AppSpace.x8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('현재 연결 상태', style: AppType.strong),
                _SettingsBadge(
                  label: label,
                  ink: ink,
                  surface: surface,
                  icon: icon,
                ),
              ],
            ),
            if (live && error != null) ...[
              const SizedBox(height: AppSpace.x8),
              Text(error, style: _quiet),
            ],
            if (_hubChanged) ...[
              const SizedBox(height: AppSpace.x8),
              const Text(
                '여기에는 저장된 연결 상태를 표시합니다. 변경사항은 저장 후 적용됩니다.',
                style: _quiet,
              ),
            ],
          ],
        ),
      );
    },
  );

  Widget _sourceCard() => _Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const Key('live-source'),
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(
            Icons.sensors,
            color: AppColors.floorBtnSelected,
          ),
          title: const Text(
            '실시간 레이더 데이터 (MedicalRadar 허브)',
            style: AppType.strong,
          ),
          subtitle: Text(
            _live ? '허브에서 1초마다 받은 값을 표시합니다.' : '저장된 측정 CSV를 재생합니다.',
            style: _quiet,
          ),
          value: _live,
          onChanged: (value) => _change(() => _live = value),
        ),
        if (_live) ...[
          const SizedBox(height: AppSpace.x12),
          TextField(
            key: const Key('hub-url'),
            controller: _hub,
            decoration: const InputDecoration(
              labelText: '대시보드 허브 URL',
              hintText: MonitorSettings.defaultHubUrl,
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => _change(() {}),
          ),
        ],
        if (_needsHubCode) ...[
          const SizedBox(height: AppSpace.x12),
          TextField(
            key: const Key('hub-access-code'),
            controller: _hubCode,
            obscureText: !_showCode,
            decoration: InputDecoration(
              labelText: '허브 접속 코드',
              helperText:
                  r'허브 PC의 data\api-tls\dashboard-access-code.txt 에 있는 한 줄',
              helperMaxLines: 2,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: _showCode ? '코드 숨기기' : '코드 보기',
                icon: Icon(_showCode ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showCode = !_showCode),
              ),
            ),
            onChanged: (_) => _change(() {}),
          ),
        ],
      ],
    ),
  );

  Widget _moduleCards() => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final enabled = controller.isLive;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _moduleCard(
            title: '무선 네트워크',
            description: '등록된 모듈의 Wi-Fi 설정을 확인하고 일괄 변경합니다.',
            label: '모듈 Wi-Fi',
            icon: Icons.wifi,
            onPressed: enabled
                ? () => showModuleWifiBatch(context, controller)
                : null,
          ),
          const SizedBox(height: AppSpace.x12),
          _moduleCard(
            key: const ValueKey('module-hub-address-entry'),
            title: '연결할 허브',
            description: '선택한 모듈이 접속하는 허브 주소를 확인하고 변경합니다.',
            label: '모듈 허브 주소',
            icon: Icons.dns_outlined,
            onPressed: enabled
                ? () => showModuleHubAddress(context, controller)
                : null,
          ),
          const SizedBox(height: AppSpace.x12),
          _notice(
            Icons.info_outline,
            enabled
                ? '모듈 변경은 해당 창에서 적용하며 [설정 저장]과 별개입니다.'
                : '모듈을 설정하려면 허브 연결 메뉴에서 실시간 레이더 데이터를 켜고 저장해 주세요.',
          ),
        ],
      );
    },
  );

  Widget _moduleCard({
    Key? key,
    required String title,
    required String description,
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
  }) => _Panel(
    child: Row(
      children: [
        _iconTile(icon),
        const SizedBox(width: AppSpace.x12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppType.strong),
              Text(description, style: _quiet),
            ],
          ),
        ),
        const SizedBox(width: AppSpace.x12),
        OutlinedButton.icon(
          key: key,
          onPressed: onPressed,
          icon: const Icon(Icons.open_in_new, size: 17),
          label: Text(label),
        ),
      ],
    ),
  );

  Widget _programCard() => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final release = controller.dashboardUpdate;
      return _Panel(
        padding: const EdgeInsets.all(AppSpace.x12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('대시보드 프로그램', style: AppType.strong),
            const SizedBox(height: AppSpace.x8),
            Row(
              children: [
                Expanded(
                  child: _version(
                    '현재 대시보드 버전',
                    controller.dashboardVersion ?? '알 수 없음',
                  ),
                ),
                const SizedBox(width: AppSpace.x8),
                Expanded(child: _version('허브의 새 버전', release?.version ?? '—')),
                if (release != null) ...[
                  const SizedBox(width: AppSpace.x8),
                  FilledButton.tonalIcon(
                    key: const ValueKey('settings-app-update'),
                    onPressed: controller.installingUpdate
                        ? null
                        : () => showDashboardUpdateDialog(context, controller),
                    icon: const Icon(Icons.download_rounded, size: 19),
                    label: Text(
                      controller.installingUpdate ? '업데이트 설치 중' : '새 버전 업데이트',
                    ),
                  ),
                ],
              ],
            ),
            if (release?.note case final note? when note.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpace.x8),
                child: Text(note, style: _quiet),
              ),
            if (release != null && _dirty.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(top: AppSpace.x4),
                child: Text(
                  '설치하면 프로그램이 다시 시작됩니다. 먼저 설정 변경사항을 저장해 주세요.',
                  style: _quiet,
                ),
              ),
            const Divider(height: AppSpace.x12),
            SwitchListTile(
              key: const Key('auto-update-switch'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('새 버전 자동 설치', style: AppType.strong),
              subtitle: const Text(
                '처리할 알림이 없을 때 1분 안내 후 설치하고 다시 켭니다.',
                style: _quiet,
              ),
              value: _autoUpdate,
              onChanged: (value) => _change(() => _autoUpdate = value),
            ),
          ],
        ),
      );
    },
  );

  Widget _version(String title, String value) => Container(
    padding: const EdgeInsets.all(AppSpace.x12),
    decoration: const BoxDecoration(
      color: AppColors.subtleSurface,
      borderRadius: BorderRadius.all(AppSpace.r8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: _quiet),
        const SizedBox(height: AppSpace.x4),
        Text(value, style: AppType.strong),
      ],
    ),
  );

  Widget _heartCorrectionCard() => _Panel(
    padding: const EdgeInsets.symmetric(
      horizontal: AppSpace.x16,
      vertical: AppSpace.x8,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.tune, color: AppColors.floorBtnSelected),
            const SizedBox(width: AppSpace.x8),
            const Text('심박 보정', style: AppType.strong),
            const SizedBox(width: AppSpace.x12),
            Expanded(
              child: Text(
                _heartCorrection.corrected
                    ? '${_heartCorrection.percent} 반영'
                    : '100% · 원본값 (기본)',
                textAlign: TextAlign.end,
                style: AppType.loud.copyWith(
                  color: AppColors.brandInk,
                  fontFeatures: AppType.tabular,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.x4),
        HeartCorrectionSlider(
          value: _heartCorrection,
          onChanged: _saving
              ? null
              : (value) => _change(() => _heartCorrection = value),
        ),
        const SizedBox(height: AppSpace.x4),
        Text(
          '예: 중앙값 80, 현재 90 → '
          '${heartRateForDisplay(90, _heartCorrection, median: 80).toStringAsFixed(1)} BPM',
          style: AppType.caption.copyWith(
            color: AppColors.brandInk,
            fontFeatures: AppType.tabular,
          ),
        ),
        const SizedBox(height: AppSpace.x4),
        const Text(
          '침대별 최근 10분 심박 중앙값에서 변동 폭을 선택한 비율만큼 반영합니다. 10분 기록이 없으면 원본값을 표시합니다.',
          style: _quiet,
        ),
        const Text('보정값 = 최근 10분 중앙값 + (현재 심박 − 중앙값) × 반영 비율', style: _quiet),
      ],
    ),
  );

  Widget _rangeCard(int metric, String title, String unit, IconData icon) {
    final range = _range(metric);
    return _Panel(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.x16,
        vertical: AppSpace.x8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.floorBtnSelected),
              const SizedBox(width: 8),
              Text(
                '$title ($unit)',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.x4),
          SettingsRangeSlider(
            metric: metric,
            title: title,
            unit: unit,
            range: range ?? _lastValidRanges[metric],
            enabled: range != null,
            onChanged: (i, value) => _change(() {
              final text = _number(value);
              _rangeFields[metric][i].value = TextEditingValue(
                text: text,
                selection: TextSelection.collapsed(offset: text.length),
              );
              _updateRangePreview(metric);
            }),
          ),
          const SizedBox(height: AppSpace.x4),
          LayoutBuilder(
            builder: (context, c) {
              final columns = c.maxWidth >= 490 ? 4 : 2;
              return Wrap(
                spacing: 8,
                runSpacing: 10,
                children: [
                  for (var i = 0; i < 4; i++)
                    SizedBox(
                      width: (c.maxWidth - 8 * (columns - 1)) / columns,
                      child: TextFormField(
                        key: ValueKey('range-$metric-$i'),
                        controller: _rangeFields[metric][i],
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: SettingsRangeSlider.boundaryLabels[i],
                          border: const OutlineInputBorder(),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.x12,
                            vertical: 6,
                          ),
                        ),
                        onChanged: (_) =>
                            _change(() => _updateRangePreview(metric)),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: AppSpace.x4),
          if (range == null)
            const Text(
              '0 이상의 숫자로 낮은 위험 < 정상 하한 ≤ 정상 상한 < 높은 위험 순서로 입력해 주세요.',
              style: TextStyle(color: AppColors.statusRed),
            )
          else ...[
            _band(
              '위험',
              '${_number(range.lowDanger)} 미만 또는 ${_number(range.highDanger)} 초과',
              AppColors.statusRed,
            ),
            _band(
              '주의',
              '${_number(range.lowDanger)} 이상 ${_number(range.lowNormal)} 미만 또는 ${_number(range.highNormal)} 초과 ${_number(range.highDanger)} 이하',
              AppColors.statusOrange,
            ),
            _band(
              '정상',
              '${_number(range.lowNormal)} 이상 ${_number(range.highNormal)} 이하',
              AppColors.statusGreen,
            ),
          ],
        ],
      ),
    );
  }

  Widget _fallLevelCard() {
    const options = [
      ('1단계 · 기본', '검증된 낙상 감지 (권장)'),
      ('2단계 · 빠르게', '감지 시간을 절반으로 줄임 (약 4초 빠름, 오알람 조금 증가)'),
      ('3단계 · 매우 빠르게', '침대 옆 바닥 반사가 1초 보이면 낙상 (오알람 많음)'),
      ('4단계 · 시연용', '침대 가장자리에 누워도 낙상 알림 (수면 중 오알람 매우 많음)'),
    ];
    final enabled = _fallLevel != null && !_saving;
    return _Panel(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.x16,
        vertical: AppSpace.x8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: AppColors.floorBtnSelected,
              ),
              SizedBox(width: AppSpace.x8),
              Text('낙상 민감도', style: AppType.strong),
              SizedBox(width: AppSpace.x12),
              Text('현재 허브 전체 침대에 적용', style: _quiet),
            ],
          ),
          const SizedBox(height: AppSpace.x4),
          if (_fallMessage != null)
            Row(
              children: [
                Expanded(child: Text(_fallMessage!, style: _quiet)),
                if (_fallLoadFailed)
                  TextButton(
                    onPressed: _saving ? null : _loadFallLevel,
                    child: const Text('다시 확인'),
                  ),
              ],
            ),
          RadioGroup<int>(
            groupValue: _fallLevel,
            onChanged: (level) {
              if (enabled && level != null) {
                _change(() => _fallLevel = level);
              }
            },
            child: Column(
              children: [
                for (var i = 0; i < options.length; i++)
                  RadioListTile<int>(
                    key: ValueKey('fall-level-${i + 1}'),
                    value: i + 1,
                    enabled: enabled,
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.x4,
                    ),
                    minTileHeight: 34,
                    selected: _fallLevel == i + 1,
                    selectedTileColor: AppColors.tintSurface,
                    shape: AppSpace.controlShape,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    horizontalTitleGap: AppSpace.x8,
                    title: Row(
                      children: [
                        SizedBox(
                          width: 138,
                          child: Text(
                            options[i].$1,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            options[i].$2,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if ((_fallLevel ?? 0) >= 3)
            const Padding(
              padding: EdgeInsets.only(top: AppSpace.x4),
              child: Text(
                '시연·시험용입니다. 실제 병동에서는 1단계를 사용하세요.',
                style: TextStyle(
                  color: AppColors.statusOrange,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _updateRangePreview(int metric) {
    if (_range(metric) case final range?) _lastValidRanges[metric] = range;
  }

  Widget _band(String label, String text, Color color) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 13,
          height: 1.3,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(width: AppSpace.x12),
      Expanded(
        child: Text(text, style: const TextStyle(fontSize: 13, height: 1.3)),
      ),
    ],
  );

  List<Widget> _floorCards() {
    final f = _floors[_floor]!;
    final total = f.visibleRooms.fold(
      0,
      (sum, name) => sum + (f.bedCount(name) ?? 0),
    );
    return [
      _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DropdownButton<int>(
                  key: const ValueKey('settings-floor'),
                  value: _floor,
                  items: [
                    for (final n in _floors.keys)
                      DropdownMenuItem(value: n, child: Text('$n층')),
                  ],
                  onChanged: (n) {
                    if (n != null) _change(() => _floor = n);
                  },
                ),
                SizedBox(
                  width: 120,
                  child: _countField(
                    'rooms-$_floor',
                    '호실 수',
                    f.count,
                    (v) => _change(() => f.updateCount(v)),
                  ),
                ),
                Text(
                  '침대 총 $total개',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text('새 호실에는 침대 1개가 생깁니다. 개수를 줄이면 뒤쪽 번호부터 제외됩니다.'),
          ],
        ),
      ),
      const SizedBox(height: 10),
      if (f.visibleRooms.isNotEmpty)
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 178,
                    child: _countField(
                      'bulk-$_floor',
                      '호실당 침대 수',
                      f.bulk,
                      (v) => _change(() => f.bulk = v),
                    ),
                  ),
                  OutlinedButton(
                    onPressed:
                        int.tryParse(f.bulk) == null || int.parse(f.bulk) > 999
                        ? null
                        : () => _change(() {
                            for (final room in f.visibleRooms) {
                              f.beds[room] = f.bulk;
                            }
                            f.bulkVersion++;
                          }),
                    child: const Text('이 층에 일괄 적용'),
                  ),
                ],
              ),
              const Divider(height: 28),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final room in f.visibleRooms)
                    SizedBox(
                      width: 145,
                      child: _countField(
                        'beds-$room-${f.bulkVersion}',
                        '$room호 침대 수',
                        f.beds[room]!,
                        (v) => _change(() {
                          f.beds[room] = v;
                        }),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
    ];
  }

  Widget _countField(
    String key,
    String label,
    String initial,
    ValueChanged<String> change,
  ) => TextFormField(
    key: ValueKey(key),
    initialValue: initial,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      isDense: true,
    ),
    onChanged: change,
  );
}

class _GroupHeading extends StatelessWidget {
  const _GroupHeading({required this.title, required this.description});

  final String title;
  final String description;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpace.x8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: AppType.strong),
        Text(description, style: _quiet),
      ],
    ),
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.padding = const EdgeInsets.all(18)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.cardBg,
    shape: const RoundedRectangleBorder(
      side: BorderSide(color: AppColors.cardBorder),
      borderRadius: BorderRadius.all(AppSpace.r12),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

const _quiet = TextStyle(
  fontSize: 14,
  height: 1.45,
  color: AppColors.textSecondary,
);

Widget _iconTile(IconData icon) => Container(
  width: 44,
  height: 44,
  decoration: const BoxDecoration(
    color: AppColors.tintSurface,
    borderRadius: BorderRadius.all(AppSpace.r12),
  ),
  child: Icon(icon, color: AppColors.brandInk, size: 23),
);

Widget _notice(IconData icon, String message, {bool error = false}) {
  final ink = error ? AppColors.statusRed : AppColors.brandInk;
  return Container(
    padding: const EdgeInsets.all(AppSpace.x12),
    decoration: BoxDecoration(
      color: error ? AppColors.riskSurface : AppColors.tintSurface,
      borderRadius: const BorderRadius.all(AppSpace.r8),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: ink),
        const SizedBox(width: AppSpace.x8),
        Expanded(
          child: Text(
            message,
            style: _quiet.copyWith(
              color: ink,
              fontWeight: error ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ],
    ),
  );
}

class _SettingsBadge extends StatelessWidget {
  const _SettingsBadge({
    super.key,
    required this.label,
    required this.ink,
    required this.surface,
    this.icon,
  });

  final String label;
  final Color ink;
  final Color surface;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: surface,
      borderRadius: const BorderRadius.all(AppSpace.r8),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.x8,
        vertical: AppSpace.x4,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: ink),
            const SizedBox(width: AppSpace.x4),
          ],
          Text(label, style: AppType.caption.copyWith(color: ink)),
        ],
      ),
    ),
  );
}
