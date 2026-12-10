import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/hub_client.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';

Future<void> showFirmwareRolloutDialog(
  BuildContext context,
  DashboardController controller, {
  FirmwareFilePicker? pickFile,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      FirmwareRolloutDialog(controller: controller, pickFile: pickFile),
);

typedef FirmwareFilePicker = Future<String?> Function();

String? _lastFirmwareFolder;

Future<String?> _pickNativeFirmwareFile() async {
  final home = Platform.environment['USERPROFILE'];
  String? initialDirectory;
  for (final folder in [
    _lastFirmwareFolder,
    if (home != null && home.isNotEmpty)
      '$home${Platform.pathSeparator}Downloads',
  ]) {
    if (folder != null && await Directory(folder).exists()) {
      initialDirectory = Platform.isWindows
          ? folder.replaceAll('/', r'\')
          : folder;
      break;
    }
  }

  final file = await openFile(
    initialDirectory: initialDirectory,
    acceptedTypeGroups: const [
      XTypeGroup(label: '펌웨어 (*.bin)', extensions: ['bin']),
    ],
  );
  if (file != null) _lastFirmwareFolder = File(file.path).parent.path;
  return file?.path;
}

class FirmwareRolloutDialog extends StatefulWidget {
  const FirmwareRolloutDialog({
    super.key,
    required this.controller,
    this.pickFile,
  });

  final DashboardController controller;
  final FirmwareFilePicker? pickFile;

  @override
  State<FirmwareRolloutDialog> createState() => _FirmwareRolloutDialogState();
}

class _FirmwareRolloutDialogState extends State<FirmwareRolloutDialog> {
  final _path = TextEditingController();
  FirmwareRollout? _rollout;
  Timer? _poll;
  bool _reading = false;
  bool _checked = false;
  bool _confirming = false;
  bool _starting = false;
  bool _picking = false;
  bool _preparing = false;
  String? _statusError;
  String? _startError;
  String? _pickerError;

  DashboardController get _controller => widget.controller;
  bool get _running => _rollout?.running ?? false;
  bool get _showStatus => _running || (!_preparing && _rollout != null);

  @override
  void initState() {
    super.initState();
    if (_controller.isLive) unawaited(_refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _path.dispose();
    super.dispose();
  }

  static String _message(Object error, String fallback) =>
      error is StateError ? error.message : fallback;

  void _schedulePoll() {
    _poll?.cancel();
    if (_running) {
      _poll = Timer(const Duration(seconds: 1), _refresh);
    }
  }

  Future<void> _refresh() async {
    if (_reading || _starting || !_controller.isLive) return;
    _poll?.cancel();
    setState(() => _reading = true);
    try {
      final rollout = await _controller.firmwareRolloutStatus();
      if (!mounted) return;
      setState(() {
        _rollout = rollout;
        _checked = true;
        _statusError = null;
        if (_running) {
          _preparing = false;
          _startError = null;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statusError = _message(error, '업데이트 상태를 확인하지 못했습니다.');
      });
    } finally {
      if (mounted) {
        setState(() => _reading = false);
        _schedulePoll();
      }
    }
  }

  String get _filePath {
    final path = _path.text.trim();
    if (path.length >= 2 && path.startsWith('"') && path.endsWith('"')) {
      return path.substring(1, path.length - 1).trim();
    }
    return path;
  }

  static String _fileName(String path) => path.split(RegExp(r'[/\\]')).last;

  bool get _hasBin =>
      _fileName(_filePath).length > 4 &&
      _filePath.toLowerCase().endsWith('.bin') &&
      !RegExp(r'[\r\n]').hasMatch(_filePath);

  bool get _canConfirm =>
      _controller.isLive &&
      _controller.modules.isNotEmpty &&
      _checked &&
      _statusError == null &&
      !_running &&
      !_reading &&
      !_confirming &&
      !_starting &&
      !_picking &&
      _hasBin;

  bool get _canPick =>
      _controller.isLive &&
      !_running &&
      !_starting &&
      !_confirming &&
      !_picking;

  Future<void> _browseForFirmware() async {
    if (!_canPick) return;
    setState(() => _picking = true);
    try {
      final file = await (widget.pickFile ?? _pickNativeFirmwareFile)();
      if (!mounted || _running || file == null) return;
      setState(() {
        _path.value = TextEditingValue(
          text: file,
          selection: TextSelection.collapsed(offset: file.length),
        );
        _pickerError = null;
        _startError = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _pickerError = '파일 선택기를 열지 못했습니다. .bin 파일 경로를 직접 붙여넣어 주세요.';
        });
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _confirmAndStart() async {
    if (!_canConfirm) return;
    final path = _filePath;
    final total = _controller.modules.length;
    final online = _controller.modules.where((module) => module.online).length;
    setState(() {
      _confirming = true;
      _startError = null;
    });
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => _StartConfirmation(
        fileName: _fileName(path),
        total: total,
        online: online,
      ),
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    if (confirmed != true || !_canConfirm) return;

    setState(() => _starting = true);
    try {
      // Another dashboard may have started one while this confirmation was
      // open. Refresh before sending the start request; the hub owns the lock.
      final latest = await _controller.firmwareRolloutStatus();
      if (!mounted) return;
      if (latest?.running ?? false) {
        setState(() {
          _rollout = latest;
          _preparing = false;
          _statusError = null;
        });
        return;
      }
      final started = await _controller.startFirmwareRollout(path);
      if (!mounted) return;
      setState(() {
        _rollout = started;
        _preparing = false;
        _statusError = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _startError = _message(error, '업데이트를 시작하지 못했습니다.'));
      }
    } finally {
      if (mounted) {
        setState(() => _starting = false);
        if (_startError != null) {
          // A response can be lost after the hub accepted the request.
          unawaited(_refresh());
        } else {
          _schedulePoll();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Do not dismiss during the start handshake, when the outcome is unknown.
    // Viewing a running job is independent of its lifetime on the hub.
    canPop: !_starting && !_picking,
    child: Dialog(
      backgroundColor: AppColors.cardBg,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SizedBox(
        width: 940,
        height: _showStatus ? 740 : 595,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, child) {
            final rollout = _rollout;
            final modules = _showStatus
                ? rollout!.modules
                : const <RolloutModule>[];
            final sections = <Widget>[
              if (_statusError case final error?) ...[
                _notice(
                  Icons.sync_problem_rounded,
                  _running ? '$error 마지막으로 받은 진행 상태를 표시합니다.' : error,
                  alert: true,
                ),
                const SizedBox(height: 12),
              ],
              if (_startError case final error?) ...[
                _notice(Icons.error_outline, error, alert: true),
                const SizedBox(height: 12),
              ],
              if (_showStatus)
                ..._status(rollout!)
              else if (!_controller.isLive)
                _notice(
                  Icons.sensors_off_outlined,
                  '펌웨어를 업데이트하려면 전체 설정에서 실시간 레이더 데이터를 켜 주세요.',
                )
              else if (!_checked && _reading)
                const LinearProgressIndicator(
                  semanticsLabel: '펌웨어 업데이트 상태 확인 중',
                )
              else
                ..._setup(),
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(),
                Expanded(
                  child: ColoredBox(
                    color: AppColors.pageBg,
                    child: ListView.builder(
                      key: ValueKey(_showStatus),
                      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                      itemCount: sections.length + modules.length,
                      itemBuilder: (context, index) => index < sections.length
                          ? sections[index]
                          : _ModuleRow(
                              module: modules[index - sections.length],
                            ),
                    ),
                  ),
                ),
                _footer(),
              ],
            );
          },
        ),
      ),
    ),
  );

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(24, 17, 14, 16),
    child: Row(
      children: [
        const _IconTile(Icons.system_update_alt_rounded),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('펌웨어 업데이트', style: _title),
              Text('병원 전체 모듈 · 순차 업데이트', style: _secondary),
            ],
          ),
        ),
        IconButton(
          tooltip: '펌웨어 업데이트 닫기',
          onPressed: _starting || _picking
              ? null
              : () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );

  Widget _firmwarePathInput() {
    final field = TextField(
      key: const ValueKey('firmware-path'),
      controller: _path,
      enabled: !_starting && !_picking,
      onChanged: (_) => setState(() {
        _startError = null;
        _pickerError = null;
      }),
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: '펌웨어 파일 경로 (.bin)',
        hintText: r'C:\Firmware\radar-firmware.bin',
        prefixIcon: const Icon(Icons.description_outlined),
        border: const OutlineInputBorder(),
        errorText: _filePath.isNotEmpty && !_hasBin
            ? '.bin 파일 경로를 입력해 주세요.'
            : null,
      ),
    );
    final button = OutlinedButton.icon(
      key: const ValueKey('firmware-find-file'),
      onPressed: _canPick ? _browseForFirmware : null,
      icon: const Icon(Icons.folder_open_outlined, size: 19),
      label: const Text('파일 찾기'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 18),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth < 380
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [field, const SizedBox(height: 8), button],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: field),
                const SizedBox(width: 10),
                button,
              ],
            ),
    );
  }

  List<Widget> _setup() {
    final modules = _controller.modules;
    final online = modules.where((module) => module.online).length;
    return [
      _surface([
        const Text('업데이트 파일', style: _section),
        const SizedBox(height: 6),
        const Text(
          '파일 찾기로 이 PC의 .bin 파일을 선택하거나 경로를 붙여넣으세요.',
          style: _secondary,
        ),
        const SizedBox(height: 12),
        _firmwarePathInput(),
        if (_pickerError case final error?) ...[
          const SizedBox(height: 8),
          _notice(Icons.error_outline, error, alert: true),
        ],
        if (_hasBin) ...[
          const SizedBox(height: 8),
          Text(
            '선택한 파일  ${_fileName(_filePath)}',
            style: _label,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ]),
      const SizedBox(height: 12),
      _surface([
        const Text('업데이트 대상', style: _section),
        const SizedBox(height: 6),
        Text(
          '허브 등록 모듈 ${modules.length}개 · 접속 중 $online개 (예상 시도)',
          style: _label,
        ),
        const SizedBox(height: 4),
        const Text(
          '연결 안 됨, 무선 업데이트 미지원, 학습·업데이트 중인 모듈은 건너뜁니다.',
          style: _secondary,
        ),
        if (modules.isEmpty) ...[
          const SizedBox(height: 8),
          const Text('허브에서 모듈을 불러온 뒤 진행할 수 있습니다.', style: _secondary),
        ],
      ]),
      const SizedBox(height: 12),
      _notice(
        Icons.info_outline,
        '업데이트 중인 모듈만 약 1분간 측정을 멈춥니다. 실패 또는 되돌림이 발생하면 즉시 중단하고 남은 모듈은 그대로 둡니다.',
      ),
    ];
  }

  List<Widget> _status(FirmwareRollout rollout) {
    final total = rollout.modules.length;
    final confirmed = rollout.count('confirmed');
    final skipped = rollout.count('skipped');
    final failed = rollout.count('failed') + rollout.count('rolled_back');
    final untouched = rollout.count('not_started');
    final settled = confirmed + skipped + failed + untouched;
    final current = rollout.modules
        .where((module) => module.serial == rollout.current)
        .firstOrNull;
    final title = switch (rollout.state) {
      'running' => '업데이트 진행 중',
      'done' => '업데이트 완료',
      'stopped' => '업데이트 중단',
      'failed' => '업데이트 실패',
      _ => '업데이트 결과',
    };
    final stopped = rollout.state == 'stopped' || rollout.state == 'failed';
    return [
      _surface([
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    key: const ValueKey('firmware-status'),
                    style: _section,
                  ),
                  if (rollout.file.isNotEmpty)
                    Text(
                      _fileName(rollout.file),
                      style: _secondary,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            if (rollout.running)
              Text('$settled / $total개 처리', style: _label)
            else
              _StateChip(stopped ? '중단됨' : '처리 종료', stopped ? _warn : _ok),
          ],
        ),
        const SizedBox(height: 14),
        if (rollout.running) ...[
          LinearProgressIndicator(
            value: total == 0 ? null : (settled / total).clamp(0, 1),
            minHeight: 8,
            borderRadius: BorderRadius.circular(6),
            semanticsLabel: '전체 업데이트 진행률',
          ),
          const SizedBox(height: 10),
          const Text(
            '한 번에 한 모듈만 전송·검증·재시작·확인합니다. 이 창을 닫아도 허브에서 계속 진행됩니다.',
            style: _secondary,
          ),
        ] else
          Wrap(
            spacing: 10,
            runSpacing: 6,
            children: [
              _StateChip('완료 $confirmed', _ok),
              _StateChip('건너뜀 $skipped', _neutral),
              _StateChip('실패·되돌림 $failed', _warn),
              _StateChip('시작 안 함 $untouched', _neutral),
            ],
          ),
      ]),
      if (rollout.running && current != null) ...[
        const SizedBox(height: 12),
        _surface([
          const Text('현재 업데이트 중', style: _label),
          const SizedBox(height: 4),
          Text('${_bed(current)} · ${current.serial}', style: _section),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: current.total > 0 ? current.progress : null,
            minHeight: 7,
            borderRadius: BorderRadius.circular(6),
            semanticsLabel: '현재 모듈 전송 진행률',
          ),
          const SizedBox(height: 6),
          Text(_transmission(current), style: _secondary),
        ]),
      ],
      if (stopped || (rollout.error?.isNotEmpty ?? false)) ...[
        const SizedBox(height: 12),
        _notice(
          Icons.warning_amber_rounded,
          [
            if (rollout.error case final error? when error.trim().isNotEmpty)
              _reasonText(error)
            else if (stopped)
              '허브가 업데이트를 중단했습니다.',
            if (stopped) '시작하지 않은 모듈은 변경하지 않았으며 기존 펌웨어로 계속 작동합니다.',
          ].join('\n'),
          alert: true,
        ),
      ],
      const SizedBox(height: 16),
      const Text('모듈별 상태', style: _section),
      const SizedBox(height: 8),
      if (rollout.modules.isEmpty)
        _surface([const Text('표시할 모듈이 없습니다.', style: _secondary)]),
    ];
  }

  Widget _footer() => DecoratedBox(
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.cardBorder)),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(22, 9, 20, 12),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          if (_statusError != null && !_running)
            TextButton.icon(
              onPressed: _reading || _starting ? null : _refresh,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('상태 다시 확인'),
            ),
          TextButton(
            onPressed: _starting || _picking
                ? null
                : () => Navigator.pop(context),
            child: const Text('닫기'),
          ),
          if (_showStatus && !_running)
            OutlinedButton.icon(
              onPressed:
                  !_controller.isLive ||
                      _statusError != null ||
                      _reading ||
                      _starting
                  ? null
                  : () {
                      _path.clear();
                      setState(() {
                        _preparing = true;
                        _startError = null;
                      });
                    },
              icon: const Icon(Icons.add, size: 18),
              label: const Text('다른 업데이트 준비'),
            ),
          if (!_showStatus && _controller.isLive)
            FilledButton.icon(
              key: const ValueKey('firmware-review'),
              onPressed: _canConfirm ? _confirmAndStart : null,
              icon: const Icon(Icons.fact_check_outlined, size: 18),
              label: Text(_starting ? '시작 확인 중…' : '업데이트 검토'),
            ),
        ],
      ),
    ),
  );
}

class _StartConfirmation extends StatelessWidget {
  const _StartConfirmation({
    required this.fileName,
    required this.total,
    required this.online,
  });

  final String fileName;
  final int total;
  final int online;

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: AppColors.cardBg,
    surfaceTintColor: Colors.transparent,
    icon: const Icon(
      Icons.warning_amber_rounded,
      color: AppColors.statusOrange,
    ),
    title: const Text('병원 전체 펌웨어를 업데이트할까요?'),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 490),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _surface([
            Text(
              fileName,
              key: const ValueKey('firmware-confirm-file'),
              style: _label,
            ),
            const SizedBox(height: 3),
            Text(
              '병원 전체 모듈 $total개를 확인하고, 접속 중인 $online개부터 차례로 업데이트합니다.',
              style: _secondary,
            ),
          ]),
          const SizedBox(height: 12),
          _notice(
            Icons.timer_outlined,
            '업데이트 중인 침대는 약 1분 동안 측정을 멈춥니다. 다른 침대의 측정은 계속됩니다.',
            alert: true,
          ),
          const SizedBox(height: 10),
          const Text(
            '허브가 각 모듈에 전송하고 검증한 뒤 재시작과 새 펌웨어를 확인합니다. 실패하면 자동으로 이전 펌웨어로 되돌릴 수 있으며, 첫 실패 또는 되돌림에서 전체 작업을 중단합니다. 이 창을 닫아도 업데이트는 계속됩니다.',
            style: _secondary,
          ),
        ],
      ),
    ),
    scrollable: true,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('취소'),
      ),
      FilledButton(
        key: const ValueKey('firmware-confirm-start'),
        onPressed: () => Navigator.pop(context, true),
        child: const Text('병원 전체 업데이트 시작'),
      ),
    ],
  );
}

class _ModuleRow extends StatelessWidget {
  const _ModuleRow({required this.module});

  final RolloutModule module;
  @override
  Widget build(BuildContext context) {
    final (label, colors) = switch (module.state) {
      'pending' => ('대기', _neutral),
      'updating' => ('업데이트 중', _info),
      'confirmed' => ('완료', _ok),
      'rolled_back' => ('되돌림', _warn),
      'failed' => ('실패', _warn),
      'skipped' => ('건너뜀', _neutral),
      'not_started' => ('시작 안 함', _neutral),
      _ => ('상태 확인 필요', _neutral),
    };
    final from = module.fromBuild;
    final to = module.build;
    final build = switch ((from, to)) {
      (final before?, final after?) => '$before → $after',
      (final before?, null) => '기존 빌드 $before',
      (null, final after?) => '대상 빌드 $after',
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: _surface([
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(_bed(module), style: _label),
                      Text(module.serial, style: _secondary),
                      if (build != null) Text(build, style: _secondary),
                    ],
                  ),
                  if (module.reason case final reason?
                      when reason.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(_reasonText(reason), style: _secondary),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            _StateChip(label, colors),
          ],
        ),
      ], padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9)),
    );
  }
}

String _bed(RolloutModule module) =>
    module.label == null || module.label!.trim().isEmpty
    ? '미설치'
    : module.label!;

String _reasonText(String reason) => switch (reason.trim()) {
  'offline' => '연결 안 됨',
  'no_wireless_update' => '무선 업데이트 미지원',
  'busy' => '학습·업데이트 중',
  _ => reason,
};

final _number = NumberFormat.decimalPattern('ko_KR');
String _transmission(RolloutModule module) => module.total <= 0
    ? '전송 준비 중'
    : '${_number.format(module.sent)} / ${_number.format(module.total)} 바이트'
          ' · ${(module.progress * 100).round()}%';

const _title = TextStyle(
  fontSize: 22,
  fontWeight: FontWeight.w800,
  color: AppColors.textPrimary,
);
const _section = TextStyle(
  fontSize: 16,
  fontWeight: FontWeight.w800,
  color: AppColors.textPrimary,
);
const _label = TextStyle(
  fontSize: 14,
  fontWeight: FontWeight.w700,
  color: AppColors.textPrimary,
);
const _secondary = TextStyle(
  fontSize: 13,
  height: 1.5,
  color: AppColors.textSecondary,
);
const _neutral = (AppColors.textSecondary, AppColors.pageBg);
const _ok = (AppColors.statusGreen, AppColors.okSurface);
const _info = (AppColors.brandInk, AppColors.tintSurface);
const _warn = (AppColors.statusOrange, AppColors.watchSurface);

Widget _surface(
  List<Widget> children, {
  EdgeInsetsGeometry padding = const EdgeInsets.all(16),
}) => Container(
  padding: padding,
  decoration: BoxDecoration(
    color: AppColors.cardBg,
    border: Border.all(color: AppColors.cardBorder),
    borderRadius: BorderRadius.circular(12),
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  ),
);

Widget _notice(IconData icon, String text, {bool alert = false}) {
  final pair = alert ? _warn : _info;
  return DecoratedBox(
    decoration: BoxDecoration(
      color: pair.$2,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 19, color: pair.$1),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: _secondary.copyWith(color: pair.$1)),
          ),
        ],
      ),
    ),
  );
}

class _IconTile extends StatelessWidget {
  const _IconTile(this.icon);

  final IconData icon;
  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(
      color: _info.$2,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Icon(icon, size: 24, color: _info.$1),
  );
}

class _StateChip extends StatelessWidget {
  const _StateChip(this.label, this.colors);

  final String label;
  final (Color, Color) colors;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: colors.$2,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Text(
        label,
        style: TextStyle(
          color: colors.$1,
          fontSize: 12,
          height: 1.3,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}
