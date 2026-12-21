import 'dart:async';

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/hub_client.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';

const _quiet = TextStyle(
  fontSize: 14,
  height: 1.45,
  color: AppColors.textSecondary,
);
const _restartWarning =
    '모든 모듈의 레이더 엔진을 다시 시작합니다. '
    '낙상 상태는 유지되고, 심박·호흡은 약 20초 동안 비어 보일 수 있습니다.';

typedef EngineActivity = ({EngineInfo? info, bool checked, bool hasError});

class EngineUpdateCard extends StatefulWidget {
  const EngineUpdateCard({
    super.key,
    required this.controller,
    required this.visible,
    required this.activity,
  });

  final DashboardController controller;
  final bool visible;
  final ValueNotifier<EngineActivity> activity;

  @override
  State<EngineUpdateCard> createState() => _EngineUpdateCardState();
}

class _EngineUpdateCardState extends State<EngineUpdateCard> {
  EngineInfo? _info;
  Timer? _poll;
  int _followUpPolls = 0;
  bool _checked = false;
  bool _reading = false;
  bool _acting = false;
  bool _confirming = false;
  String? _readError;
  String? _actionError;

  DashboardController get _controller => widget.controller;
  bool get _busy => _reading || _acting || _confirming;
  bool get _canChange =>
      !_busy && _readError == null && _info?.state != 'testing';

  void _publishActivity() {
    widget.activity.value = (
      info: _info,
      checked: _checked || _readError != null,
      hasError: _readError != null,
    );
  }

  @override
  void initState() {
    super.initState();
    if (_controller.isLive) unawaited(_refresh());
  }

  @override
  void didUpdateWidget(covariant EngineUpdateCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible &&
        !oldWidget.visible &&
        !(_info?.polling ?? false) &&
        _followUpPolls == 0) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (_busy || !_controller.isLive) return;
    if (_followUpPolls > 0 || (_info?.polling ?? false)) {
      _poll = Timer(const Duration(seconds: 3), () {
        if (_followUpPolls > 0) _followUpPolls--;
        unawaited(_refresh());
      });
    }
  }

  Future<void> _refresh() async {
    if (_busy || !_controller.isLive) return;
    _poll?.cancel();
    setState(() => _reading = true);
    try {
      final info = await Future<EngineInfo?>.sync(_controller.engineStatus);
      if (!mounted) return;
      setState(() {
        _info = info;
        _checked = true;
        _readError = null;
        if (info == null ||
            info.state == 'testing' ||
            info.state == 'watching') {
          _followUpPolls = 0;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _readError = _message(error, '엔진 상태를 확인하지 못했습니다.'));
    } finally {
      if (mounted) {
        setState(() => _reading = false);
        _publishActivity();
        _schedulePoll();
      }
    }
  }

  Future<void> _run(
    Future<void> Function() action, {
    int followUps = 0,
    bool reload = true,
  }) async {
    if (_busy) return;
    _poll?.cancel();
    setState(() {
      _acting = true;
      _actionError = null;
    });
    var shouldReload = reload;
    try {
      await action();
      if (!mounted) return;
      _followUpPolls = followUps;
    } catch (error) {
      if (!mounted) return;
      shouldReload = true;
      setState(() => _actionError = _message(error, '엔진 업데이트 요청에 실패했습니다.'));
    } finally {
      if (mounted) {
        setState(() => _acting = false);
        if (shouldReload) {
          await _refresh();
        } else {
          _schedulePoll();
        }
      }
    }
  }

  Future<void> _setAuto(bool auto) => _run(() async {
    final info = await _controller.setEngineAuto(auto);
    if (mounted) {
      setState(() => _info = info);
      _publishActivity();
    }
  }, reload: false);

  Future<void> _confirm(
    String title,
    String label,
    Future<void> Function() action,
  ) async {
    if (!_canChange) return;
    _poll?.cancel();
    setState(() => _confirming = true);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: const Text(_restartWarning),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(label),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _confirming = false);
    if (confirmed == true) {
      await _run(action, followUps: 4);
    } else {
      _schedulePoll();
    }
  }

  static String _message(Object error, String fallback) =>
      error is StateError ? error.message : fallback;

  static String _version(String? version) => version ?? '기본 엔진 (설치 키트)';

  static String _status(EngineInfo info) => switch (info.state) {
    'idle' => '대기',
    'checking' => '확인 중',
    'testing' => '시험 중 (녹화 데이터로 자체 시험)',
    'watching' => '적용됨 · 10분간 이상 감시',
    'failed' => '실패',
    'rolled back' => '이전 엔진으로 되돌림',
    _ => '알 수 없음',
  };

  static String _detail(String detail) => detail
      .replaceAll(
        'no module profile to test the engine with',
        '엔진 시험에 사용할 모듈 프로필이 없습니다.',
      )
      .replaceAllMapped(
        RegExp(r'engine did not finish the self-test in (\d+) s'),
        (match) => '${match[1]}초 안에 자체 시험을 마치지 못했습니다.',
      )
      .replaceAllMapped(
        RegExp(r'engine did not start with ([^:]+):'),
        (match) => '모듈 프로필 ${match[1]}로 엔진을 시작하지 못했습니다.',
      )
      .replaceAllMapped(
        RegExp(r'engine answered (\d+) of (\d+) recorded frames'),
        (match) => '녹화 프레임 ${match[2]}개 중 ${match[1]}개에 응답했습니다.',
      )
      .replaceAll(
        'engine reported errors on recorded frames',
        '녹화 프레임 처리 중 엔진 오류가 발생했습니다.',
      )
      .replaceAll(' -> kit (', ' → 기본 엔진 (')
      .replaceAll(' -> ', ' → ')
      .replaceAll('(manual)', '(수동 되돌림)')
      .replaceAllMapped(
        RegExp(r'engine stopped on ([^)]+)'),
        (match) => '${match[1]} 모듈의 엔진 중지',
      );

  static String _result(String result) => switch (result) {
    'applied' => '적용',
    'self-test failed' => '자체 시험 실패',
    'rolled back' => '되돌림',
    _ => '알 수 없음',
  };

  static String _published(String value) {
    final date = DateTime.tryParse(value);
    return date == null
        ? value
        : DateFormat('yyyy.MM.dd').format(date.toLocal());
  }

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.cardBg,
    shape: const RoundedRectangleBorder(
      side: BorderSide(color: AppColors.cardBorder),
      borderRadius: BorderRadius.all(AppSpace.r12),
    ),
    child: Padding(
      padding: const EdgeInsets.all(AppSpace.x12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('레이더 엔진', style: AppType.strong),
          const SizedBox(height: AppSpace.x8),
          if (!_controller.isLive)
            const Text('레이더 엔진을 업데이트하려면 실시간 허브에 연결해 주세요.', style: _quiet)
          else if (_info case final info?)
            ..._contents(info)
          else if (_readError case final error?) ...[
            Text(error, style: _quiet),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: _busy ? null : _refresh,
                child: const Text('상태 다시 확인'),
              ),
            ),
          ] else if (_checked)
            const Text('이 허브는 엔진 업데이트를 지원하지 않습니다 (허브 업데이트 필요)', style: _quiet)
          else
            const Text('엔진 상태 확인 중…', style: _quiet),
        ],
      ),
    ),
  );

  List<Widget> _contents(EngineInfo info) {
    final activePackage = info.packages
        .where((package) => package.version == info.active)
        .firstOrNull;
    final newest = info.packages.firstOrNull;
    final hasNew = newest != null && newest.version != info.active;
    final failed = newest != null && info.failed.contains(newest.version);
    final badStatus = info.state == 'failed' || info.state == 'rolled back';
    final history = info.history.reversed.take(5).toList();
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _versionTile(
              '실행 중 엔진',
              _version(info.active),
              activePackage?.note,
            ),
          ),
          const SizedBox(width: AppSpace.x8),
          Expanded(
            child: _versionTile(
              '받은 최신 엔진',
              newest?.version ?? '받은 엔진 없음',
              newest?.note,
              extra: newest == null
                  ? null
                  : [
                      if (newest.published case final published?)
                        '게시일 ${_published(published)}',
                      if (!hasNew) '최신 엔진 사용 중',
                    ].join(' · '),
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpace.x8),
      Semantics(
        liveRegion: true,
        child: Text(
          '상태  ${_status(info)}',
          style: AppType.meta.copyWith(
            color: badStatus ? AppColors.statusRed : AppColors.brandInk,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      if (badStatus && info.detail.isNotEmpty)
        Text(_detail(info.detail), style: _quiet),
      Text('마지막 확인  ${info.lastCheck ?? '아직 확인하지 않음'}', style: _quiet),
      if (info.lastError case final error? when error.isNotEmpty)
        Text('마지막 오류  $error', style: _quiet),
      if (failed)
        const Text(
          '자체 시험 실패로 자동 적용하지 않음',
          style: TextStyle(color: AppColors.statusOrange, fontSize: 14),
        ),
      if (_readError case final error?)
        Text('$error 마지막으로 받은 상태를 표시합니다.', style: _quiet),
      if (_actionError case final error?)
        Text(
          error,
          style: const TextStyle(color: AppColors.statusRed, fontSize: 14),
        ),
      const Divider(height: AppSpace.x12),
      Wrap(
        spacing: AppSpace.x8,
        runSpacing: AppSpace.x8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 220,
            child: SwitchListTile(
              key: const ValueKey('engine-auto'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('새 엔진 자동 적용', style: AppType.meta),
              subtitle: const Text('자체 시험 후 자동 적용', style: _quiet),
              value: info.auto,
              onChanged: _canChange ? _setAuto : null,
            ),
          ),
          OutlinedButton.icon(
            key: const ValueKey('engine-check'),
            onPressed: _busy || info.state == 'testing'
                ? null
                : () => _run(_controller.checkEngine, followUps: 4),
            icon: const Icon(Icons.refresh, size: 19),
            label: const Text('지금 확인'),
          ),
          FilledButton.tonalIcon(
            key: const ValueKey('engine-apply'),
            onPressed: _canChange && hasNew
                ? () => _confirm(
                    '새 레이더 엔진을 적용할까요?',
                    '엔진 적용',
                    () => _controller.applyEngine(newest.version),
                  )
                : null,
            icon: const Icon(Icons.system_update_alt_rounded, size: 19),
            label: const Text('엔진 적용'),
          ),
          OutlinedButton.icon(
            key: const ValueKey('engine-rollback'),
            onPressed: _canChange && info.active != null
                ? () => _confirm(
                    '이전 엔진으로 되돌릴까요?',
                    '되돌리기',
                    _controller.rollbackEngine,
                  )
                : null,
            icon: const Icon(Icons.history, size: 19),
            label: const Text('이전 엔진으로 되돌리기'),
          ),
        ],
      ),
      const Divider(height: AppSpace.x12),
      ExpansionTile(
        key: const ValueKey('engine-history'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: AppSpace.x8),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        visualDensity: VisualDensity.compact,
        title: Text('최근 기록 (${history.length})', style: AppType.meta),
        children: [
          if (history.isEmpty) const Text('최근 적용 기록이 없습니다.', style: _quiet),
          for (final entry in history)
            Text(
              '${entry.at}  ${entry.hasFrom ? entry.from ?? '기본 엔진' : '—'} → ${entry.to ?? '기본 엔진'} · ${_result(entry.result)}',
              style: _quiet,
            ),
        ],
      ),
    ];
  }

  Widget _versionTile(
    String title,
    String version,
    String? note, {
    String? extra,
  }) => Container(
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
        Text(version, style: AppType.strong),
        if (note != null && note.trim().isNotEmpty) Text(note, style: _quiet),
        if (extra != null && extra.isNotEmpty) Text(extra, style: _quiet),
      ],
    ),
  );
}
