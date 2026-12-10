import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/monitor_settings.dart';
import '../services/hub_access.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';
import 'module_hub_address_dialog.dart';
import 'module_wifi_dialog.dart';

Future<void> showGlobalSettings(
  BuildContext context,
  DashboardController controller,
) async {
  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _GlobalSettings(controller: controller),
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
  bool edited = false;

  int? get roomCount {
    final n = int.tryParse(count);
    return n != null && n >= 0 && n <= math.max(99, original.length) ? n : null;
  }

  void updateCount(String value) {
    count = value;
    edited = true;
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

class _GlobalSettings extends StatefulWidget {
  const _GlobalSettings({required this.controller});
  final DashboardController controller;

  @override
  State<_GlobalSettings> createState() => _GlobalSettingsState();
}

class _GlobalSettingsState extends State<_GlobalSettings>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  late final _ranges = [
    for (final range in [
      widget.controller.settings.heart,
      widget.controller.settings.breath,
    ])
      range.boundaries.map(_number).toList(),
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
  late bool _live = widget.controller.settings.hubUrl != null;
  late bool _autoUpdate = widget.controller.settings.autoUpdate;
  late final _hub = TextEditingController(
    text: widget.controller.settings.hubUrl ?? MonitorSettings.defaultHubUrl,
  );
  late final _hubCode = TextEditingController(
    text: widget.controller.settings.hubAccessCode ?? '',
  );
  bool _showCode = false;
  late final _hospital = TextEditingController(
    text: widget.controller.settings.hospitalName,
  );

  @override
  void dispose() {
    _tabs.dispose();
    _hub.dispose();
    _hubCode.dispose();
    _hospital.dispose();
    super.dispose();
  }

  VitalRange? _range(int metric) {
    final v = _ranges[metric].map(double.tryParse).toList();
    if (v.contains(null)) return null;
    final r = VitalRange(v[0]!, v[1]!, v[2]!, v[3]!);
    return r.isValid ? r : null;
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final heart = _range(0);
    final breath = _range(1);
    if (heart == null || breath == null) {
      _tabs.animateTo(0);
      setState(
        () => _error =
            '${heart == null ? '심박' : '호흡'}의 낮은 쪽부터 경계값을 순서대로 입력해 주세요.',
      );
      return;
    }
    final hospital = _hospital.text.trim();
    if (hospital.isEmpty) {
      _tabs.animateTo(0);
      setState(() => _error = '병원 이름을 입력해 주세요.');
      return;
    }
    final hub = _hub.text.trim();
    if (_live && !MonitorSettings.isValidHubUrl(hub)) {
      _tabs.animateTo(0);
      setState(
        () => _error =
            '대시보드 허브 URL을 http://127.0.0.1:8770 또는 https://192.168.0.10:8770 형식으로 입력해 주세요.',
      );
      return;
    }
    final code = _hubCode.text.trim();
    if (_live && hub.startsWith('https://') && !HubAccess.isValidCode(code)) {
      _tabs.animateTo(0);
      setState(
        () => _error =
            '다른 PC의 허브에는 허브 접속 코드가 필요합니다. 허브 PC의 data\\api-tls\\dashboard-access-code.txt 에 있는 한 줄을 붙여 넣어 주세요.',
      );
      return;
    }
    final overrides = {...widget.controller.settings.floorOverrides};
    for (final f in _floors.values.where((f) => f.edited)) {
      try {
        overrides[f.floor] = f.buildLayout();
      } on FormatException catch (e) {
        _tabs.animateTo(1);
        setState(() {
          _floor = f.floor;
          _error = e.message;
        });
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.saveSettings(
        MonitorSettings(
          heart: heart,
          breath: breath,
          floorOverrides: overrides,
          hubUrl: _live ? hub : null,
          hubAccessCode: _live && hub.startsWith('https://') ? code : null,
          hospitalName: hospital,
          layoutPresets: widget.controller.settings.layoutPresets,
          autoUpdate: _autoUpdate,
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e is StateError ? e.message : '설정을 저장하지 못했습니다. $e';
        });
      }
    }
  }

  void _change(VoidCallback update) => setState(() {
    _error = null;
    update();
  });

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Dialog(
      backgroundColor: AppColors.pageBg,
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 760,
        height: 650,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: Colors.white,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 16, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.settings_outlined,
                          color: AppColors.floorBtnSelected,
                        ),
                        const SizedBox(width: 10),
                        const Text(
                          '전체 설정',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (widget.controller.isLive)
                          Expanded(
                            child: Wrap(
                              alignment: WrapAlignment.end,
                              children: [
                                TextButton.icon(
                                  onPressed: _saving
                                      ? null
                                      : () => showModuleWifiBatch(
                                          context,
                                          widget.controller,
                                        ),
                                  icon: const Icon(Icons.wifi, size: 18),
                                  label: const Text('모듈 Wi-Fi'),
                                ),
                                TextButton.icon(
                                  key: const ValueKey(
                                    'module-hub-address-entry',
                                  ),
                                  onPressed: _saving
                                      ? null
                                      : () => showModuleHubAddress(
                                          context,
                                          widget.controller,
                                        ),
                                  icon: const Icon(
                                    Icons.dns_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('모듈 허브 주소'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    TabBar(
                      controller: _tabs,
                      tabs: const [
                        Tab(text: '심박·호흡 범위'),
                        Tab(text: '층별 호실·침대'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: AbsorbPointer(
                absorbing: _saving,
                child: TabBarView(
                  controller: _tabs,
                  children: [
                    ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        _hospitalCard(),
                        const SizedBox(height: 10),
                        _rangeCard(0, '심박', 'BPM', Icons.favorite_outline),
                        const SizedBox(height: 10),
                        _rangeCard(1, '호흡', 'RPM', Icons.air),
                        const Padding(
                          padding: EdgeInsets.fromLTRB(6, 12, 6, 0),
                          child: Text(
                            '저장하면 모든 층의 카드, 처리할 알림과 알림 이력을 이 범위로 판정합니다.',
                          ),
                        ),
                        const SizedBox(height: 10),
                        _sourceCard(),
                      ],
                    ),
                    _floorPanel(),
                  ],
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      color: AppColors.statusRed,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    child: const Text('취소'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: const Icon(Icons.check),
                    label: Text(_saving ? '저장 중' : '설정 저장'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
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
            ),
            onChanged: (_) => _change(() {}),
          ),
        ),
      ],
    ),
  );

  Widget _sourceCard() => _Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
            key: const Key('live-source'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(
              Icons.sensors,
              color: AppColors.floorBtnSelected,
            ),
            title: const Text(
              '실시간 레이더 데이터 (MedicalRadar 허브)',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              _live ? '허브에서 1초마다 받은 값을 표시합니다.' : '저장된 측정 CSV를 재생합니다.',
            ),
            value: _live,
            onChanged: (value) => _change(() => _live = value),
          ),
        ),
        if (_live)
          TextField(
            key: const Key('hub-url'),
            controller: _hub,
            decoration: const InputDecoration(
              labelText: '대시보드 허브 URL',
              hintText: MonitorSettings.defaultHubUrl,
            ),
            onChanged: (_) => _change(() {}),
          ),
        if (_live && _hub.text.trim().startsWith('https://')) ...[
          const SizedBox(height: 10),
          TextField(
            key: const Key('hub-access-code'),
            controller: _hubCode,
            obscureText: !_showCode,
            decoration: InputDecoration(
              labelText: '허브 접속 코드',
              helperText:
                  '허브 PC의 data\\api-tls\\dashboard-access-code.txt 에 있는 한 줄',
              suffixIcon: IconButton(
                tooltip: _showCode ? '코드 숨기기' : '코드 보기',
                icon: Icon(_showCode ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showCode = !_showCode),
              ),
            ),
            onChanged: (_) => _change(() {}),
          ),
        ],
        const Divider(height: 22),
        Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
            key: const Key('auto-update-switch'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(
              Icons.system_update_rounded,
              color: AppColors.floorBtnSelected,
            ),
            title: const Text(
              '새 버전 자동 설치',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            subtitle: const Text(
              '처리할 알림이 없을 때 1분 안내 후 설치하고 다시 켭니다. '
              '끄면 [새 버전 업데이트] 버튼으로만 설치합니다.',
            ),
            value: _autoUpdate,
            onChanged: (value) => _change(() => _autoUpdate = value),
          ),
        ),
      ],
    ),
  );

  Widget _rangeCard(int metric, String title, String unit, IconData icon) {
    final range = _range(metric);
    const labels = ['위험 미만', '주의 미만', '주의 초과', '위험 초과'];
    return _Panel(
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
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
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
                        initialValue: _ranges[metric][i],
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: labels[i],
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (v) =>
                            _change(() => _ranges[metric][i] = v.trim()),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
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

  Widget _band(String label, String text, Color color) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(color: color, fontWeight: FontWeight.w800),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(text)),
      ],
    ),
  );

  Widget _floorPanel() {
    final f = _floors[_floor]!;
    final total = f.visibleRooms.fold(
      0,
      (sum, name) => sum + (f.bedCount(name) ?? 0),
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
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
                          int.tryParse(f.bulk) == null ||
                              int.parse(f.bulk) > 999
                          ? null
                          : () => _change(() {
                              for (final room in f.visibleRooms) {
                                f.beds[room] = f.bulk;
                              }
                              f.bulkVersion++;
                              f.edited = true;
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
                            f.edited = true;
                          }),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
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

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: AppColors.cardBorder),
      borderRadius: BorderRadius.circular(14),
    ),
    child: child,
  );
}
