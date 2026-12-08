import 'dart:async';

// Uses Material widgets to match the surrounding dashboard dialogs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../services/hub_client.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';

const _ink = AppColors.floorBtnSelected;
const _muted = Color(0xFF526076);
const _red = Color(0xFFA8262A);
const _amber = Color(0xFF79500D);
const _interval = Duration(seconds: 2);
const _helper = TextStyle(color: _muted, fontSize: 13, height: 1.5);
const _requestError = '허브 주소 변경 요청 결과를 확인하지 못했습니다. 다시 시도해 주세요.';

Future<void> showModuleHubAddress(
  BuildContext context,
  DashboardController controller,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => ModuleHubAddressDialog(controller: controller),
);

class ModuleHubAddressDialog extends StatefulWidget {
  const ModuleHubAddressDialog({super.key, required this.controller});

  final DashboardController controller;

  @override
  State<ModuleHubAddressDialog> createState() => _ModuleHubAddressDialogState();
}

class _ModuleHubAddressDialogState extends State<ModuleHubAddressDialog> {
  final _form = GlobalKey<FormState>();
  final _host = TextEditingController();
  final _port = TextEditingController(text: '55011');
  final _selected = <String>{};
  Map<String, ModuleHubAddress>? _rows;
  late final Timer _poll;
  bool _reading = false;
  bool _writing = false;
  bool _confirming = false;
  bool _readFailed = false;
  int _generation = 0;
  String? _error;
  bool _unreachable = false;
  bool _force = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _poll = Timer.periodic(_interval, (_) => unawaited(_refresh()));
  }

  @override
  void dispose() {
    _poll.cancel();
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_reading || _writing) return;
    _reading = true;
    final generation = _generation;
    try {
      final result = await widget.controller.allModuleHubAddresses();
      if (!mounted || generation != _generation) return;
      setState(() {
        final previouslyEligible = _selected.where(_eligible).toSet();
        _rows = {for (final address in result) address.serial: address};
        _readFailed = false;
        final nowEligible = _selected.where(_eligible).toSet();
        if (previouslyEligible.length != nowEligible.length ||
            !previouslyEligible.containsAll(nowEligible)) {
          _clearError();
        }
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _readFailed = true);
      }
    } finally {
      _reading = false;
    }
  }

  Iterable<String> get _serials => {
    ...widget.controller.modules.map((module) => module.serial),
    ...?_rows?.keys,
  };

  bool _eligible(String serial) {
    final row = _rows?[serial];
    final state = row?.wantedState;
    return !(_rows == null || _readFailed) &&
        state != 'applying' &&
        state != 'moved' &&
        row?.hubState != 'trial';
  }

  bool _canCancel(ModuleHubAddress? row) =>
      row?.wantedState == 'pending' &&
      row?.wantedAddress != null &&
      row?.hubState != 'trial';

  void _clearError() {
    _error = null;
    _unreachable = false;
    _force = false;
  }

  void _changeDraft() {
    if (_error != null || _force) setState(_clearError);
  }

  String? _validateHost(String? raw) {
    final chunks = (raw ?? '').trim().split('.');
    final octet = RegExp(r'^(0|[1-9][0-9]{0,2})$');
    if (chunks.length == 4 &&
        chunks.every(
          (part) => octet.hasMatch(part) && int.parse(part) <= 255,
        )) {
      return null;
    }
    return '192.168.0.10 같은 IPv4 주소를 입력해 주세요.';
  }

  String? _validatePort(String? raw) {
    final value = (raw ?? '').trim();
    final port = RegExp(r'^[0-9]{1,5}$').hasMatch(value)
        ? int.tryParse(value)
        : null;
    return port != null && port >= 1 && port <= 65535
        ? null
        : '1~65535 사이 포트를 입력해 주세요.';
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String action,
    required Key actionKey,
    required bool warning,
  }) async {
    FocusScope.of(context).unfocus();
    setState(() => _confirming = true);
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        icon: Icon(
          warning ? Icons.warning_amber_rounded : Icons.swap_horiz,
          color: warning ? _red : _ink,
        ),
        title: Text(title),
        content: SizedBox(width: 430, child: Text(message, style: _helper)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: actionKey,
            style: warning
                ? FilledButton.styleFrom(backgroundColor: _red)
                : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (!mounted) return false;
    setState(() => _confirming = false);
    return confirmed == true;
  }

  Future<void> _send() async {
    if (_writing || _confirming || !(_form.currentState?.validate() ?? false)) {
      return;
    }
    final serials =
        _serials.where((s) => _selected.contains(s) && _eligible(s)).toList()
          ..sort();
    if (serials.isEmpty) return;
    final address = _host.text.trim();
    final port = int.parse(_port.text.trim());
    final force = _unreachable && _force;
    final count = serials.length;
    final sample = serials.take(3).join(', ');
    final who = count > 3 ? '$sample 외 ${count - 3}대' : sample;
    final confirmed = await _confirm(
      title: force ? '응답하지 않는 주소로 강제 변경할까요?' : '모듈이 접속할 허브를 바꿀까요?',
      message:
          '$who · $count대 → $address:$port\n\n'
          '${force ? '현재 새 주소의 허브가 응답하지 않지만 변경을 보냅니다. ' : '새 허브를 먼저 켜고 해당 포트를 열어 주세요. '}'
          '모듈이 재시작하는 동안 측정이 1~2분 끊길 수 있습니다. '
          '새 허브에 120초 안에 연결하지 못하면 원래 허브로 자동 복귀합니다.\n\n'
          '오프라인 모듈은 다음 접속 때 적용합니다. 옮겨 간 모듈은 이 목록에 “이동함”으로 남고 새 허브 대시보드에서 확인할 수 있습니다.',
      action: force ? '강제로 보내기' : '변경 보내기',
      actionKey: ValueKey(force ? 'hub-force-confirm' : 'hub-send-confirm'),
      warning: force,
    );
    if (!confirmed) return;
    if (serials.any((s) => !_eligible(s))) {
      setState(() {
        _clearError();
        _error = '선택한 모듈의 상태가 바뀌었습니다. 대상을 확인하고 다시 시도해 주세요.';
      });
      return;
    }
    await _write(serials, address, port: port, force: force);
  }

  Future<void> _cancelPending(ModuleHubAddress row) async {
    if (_writing || _confirming || !_canCancel(row) || _readFailed) return;
    final confirmed = await _confirm(
      title: '대기 중인 변경을 취소할까요?',
      message:
          '${row.serial}에 저장된 ${row.wantedAddress} 변경만 취소합니다. '
          '모듈이 현재 사용하는 허브 주소는 바뀌지 않습니다.',
      action: '대기 변경 취소',
      actionKey: const ValueKey('hub-cancel-confirm'),
      warning: false,
    );
    if (!confirmed) return;
    final latest = _rows?[row.serial];
    if (!_canCancel(latest) ||
        latest?.wantedAddress != row.wantedAddress ||
        _readFailed) {
      setState(() {
        _clearError();
        _error = '대기 상태가 바뀌어 취소하지 않았습니다. 현재 상태를 확인해 주세요.';
      });
      return;
    }
    await _write([row.serial], null);
  }

  Future<void> _write(
    List<String> serials,
    String? address, {
    int port = 55011,
    bool force = false,
  }) async {
    setState(() {
      _generation++;
      _writing = true;
      _clearError();
    });
    try {
      final result = await widget.controller.setModuleHubAddress(
        serials,
        address,
        port: port,
        force: force,
      );
      if (!mounted) return;
      setState(() {
        _rows = {...?_rows, for (final row in result) row.serial: row};
        if (address != null) _selected.removeAll(serials);
      });
    } on StateError catch (error) {
      if (!mounted) return;
      final raw = error.message.toString();
      final unavailable =
          raw.startsWith('그 주소에서 허브가 응답하지 않습니다.') ||
          raw.startsWith('nothing answers at');
      final text = unavailable
          ? '그 주소에서 허브가 응답하지 않습니다. 새 허브를 먼저 켜고, 입력한 포트가 열려 있는지 확인해 주세요.'
          : RegExp('[가-힣]').hasMatch(raw)
          ? raw
          : _requestError;
      setState(() {
        _error = text;
        _unreachable = address != null && unavailable;
      });
    } catch (_) {
      if (mounted) setState(() => _error = _requestError);
    } finally {
      if (mounted) {
        setState(() => _writing = false);
        unawaited(_refresh());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final serials = _serials.toList()..sort();
    final beds = {
      for (final module in widget.controller.modules)
        module.serial: module.label,
    };
    final selectable = serials.where(_eligible).toList();
    final selectedCount = selectable.where(_selected.contains).length;
    final all = selectable.isNotEmpty && selectedCount == selectable.length;
    final editing = !_writing && !_confirming;
    final canSend = editing && selectedCount > 0;
    return PopScope(
      canPop: !_writing,
      child: Dialog(
        backgroundColor: AppColors.pageBg,
        insetPadding: const EdgeInsets.all(18),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 1130,
          height: 696,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(23, 15, 23, 13),
                  child: Row(
                    children: [
                      const Icon(Icons.dns_outlined, color: _ink, size: 27),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '모듈 허브 주소',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              '모듈이 접속할 허브를 변경합니다. 대시보드가 접속하는 허브 URL은 바뀌지 않습니다.',
                              style: _helper,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '닫기',
                        onPressed: editing
                            ? () => Navigator.pop(context)
                            : null,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1, color: AppColors.cardBorder),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, viewport) {
                    final table = _table(
                      serials: serials,
                      beds: beds,
                      selectable: selectable,
                      selectedCount: selectedCount,
                      all: all,
                      editing: editing,
                    );
                    final heading = <Widget>[
                      const _Panel(
                        color: Color(0xFFE9F0FE),
                        child: Text(
                          '서버 PC나 IP를 바꿀 때 새 허브를 먼저 켜고 주소를 입력하세요. 모듈은 재시작 후 120초 동안 새 허브 연결을 시도하며, 실패하면 원래 허브로 돌아옵니다.\n'
                          '꺼진 모듈은 다음 접속 때 적용합니다. 옮겨 간 모듈은 이 목록에 “이동함”으로 남고 새 허브에서 확인할 수 있습니다.',
                          style: _helper,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              '이 허브의 모듈',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Text(
                            '2초마다 새로 고침 · $selectedCount대 선택',
                            style: _helper,
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      if (_readFailed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  '모듈 상태를 조회하지 못했습니다. 연결을 다시 확인하는 중입니다.',
                                  style: TextStyle(color: _red, fontSize: 13),
                                ),
                              ),
                              TextButton(
                                onPressed: editing ? _refresh : null,
                                child: const Text('다시 조회'),
                              ),
                            ],
                          ),
                        ),
                    ];
                    final inputs = <Widget>[
                      const SizedBox(height: 12),
                      _inputPanel(editing: editing),
                    ];
                    if (viewport.maxHeight < 515 || viewport.maxWidth < 630) {
                      return SingleChildScrollView(
                        key: const ValueKey('hub-compact-body'),
                        padding: const EdgeInsets.fromLTRB(24, 14, 24, 13),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ...heading,
                            SizedBox(height: 280, child: table),
                            ...inputs,
                          ],
                        ),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(24, 14, 24, 13),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ...heading,
                          Expanded(child: table),
                          ...inputs,
                        ],
                      ),
                    );
                  },
                ),
              ),
              const Divider(height: 1, color: AppColors.cardBorder),
              ColoredBox(
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 7, 24, 7),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: editing
                            ? () => Navigator.pop(context)
                            : null,
                        child: const Text('닫기'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        key: const ValueKey('hub-send'),
                        style: _force
                            ? FilledButton.styleFrom(backgroundColor: _red)
                            : null,
                        onPressed: canSend ? _send : null,
                        icon: Icon(
                          _force
                              ? Icons.warning_amber_rounded
                              : Icons.send_outlined,
                          size: 17,
                        ),
                        label: Text(
                          _writing
                              ? '요청 중…'
                              : _force
                              ? '강제로 보내기'
                              : '변경 보내기',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _inputPanel({required bool editing}) => _Panel(
    color: Colors.white,
    child: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '새 모듈 허브 주소',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 245,
                child: TextFormField(
                  key: const ValueKey('hub-address'),
                  enabled: editing,
                  controller: _host,
                  decoration: const InputDecoration(
                    labelText: 'IPv4 주소',
                    hintText: '192.168.0.10',
                    isDense: true,
                    border: OutlineInputBorder(),
                    errorMaxLines: 2,
                  ),
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => _changeDraft(),
                  validator: _validateHost,
                ),
              ),
              SizedBox(
                width: 164,
                child: TextFormField(
                  key: const ValueKey('hub-port'),
                  enabled: editing,
                  controller: _port,
                  decoration: const InputDecoration(
                    labelText: '포트',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _changeDraft(),
                  validator: _validatePort,
                ),
              ),
              const Text(
                '서버에서 모듈 연결용 TCP 포트가 열려 있어야 합니다. 기본값은 55011입니다.',
                style: _helper,
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                key: const ValueKey('hub-error'),
                style: const TextStyle(
                  color: _red,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
          if (_unreachable)
            Material(
              type: MaterialType.transparency,
              child: CheckboxListTile(
                key: const ValueKey('hub-force'),
                dense: true,
                visualDensity: VisualDensity.compact,
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  '새 허브가 응답하지 않아도 보내기 · 실패하면 2분 뒤 자동 복귀',
                  style: TextStyle(color: _red, fontWeight: FontWeight.w700),
                ),
                value: _force,
                onChanged: editing
                    ? (value) => setState(() => _force = value ?? false)
                    : null,
              ),
            ),
        ],
      ),
    ),
  );

  Widget _table({
    required List<String> serials,
    required Map<String, String?> beds,
    required List<String> selectable,
    required int selectedCount,
    required bool all,
    required bool editing,
  }) {
    if (_rows == null && serials.isEmpty) {
      return Center(
        child: _readFailed
            ? const Text('표시할 모듈 정보를 받지 못했습니다.')
            : const CircularProgressIndicator(),
      );
    }
    if (serials.isEmpty) {
      return const Center(child: Text('이 허브에 등록된 모듈이 없습니다.'));
    }
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: constraints.maxWidth.clamp(865.0, double.infinity),
          child: Column(
            children: [
              _tableRow([
                Checkbox(
                  key: const ValueKey('hub-select-all'),
                  tristate: true,
                  value: all
                      ? true
                      : selectedCount > 0
                      ? null
                      : false,
                  onChanged: editing && selectable.isNotEmpty
                      ? (_) => setState(() {
                          if (all) {
                            _selected.removeAll(selectable);
                          } else {
                            _selected.addAll(selectable);
                          }
                          _clearError();
                        })
                      : null,
                ),
                const Text('침대'),
                const Text('시리얼'),
                const Text('현재 허브 · 마지막 보고'),
                const Text('이 허브와 연결'),
                const Text('변경 상태 / 대상'),
                const Text('대기 변경'),
              ], header: true),
              Expanded(
                child: ListView.builder(
                  key: const ValueKey('hub-address-table'),
                  itemCount: serials.length,
                  itemBuilder: (context, index) {
                    final serial = serials[index];
                    final row = _rows?[serial];
                    final moved = row?.wantedState == 'moved';
                    final reason = _reason(row);
                    final target = row?.wantedAddress;
                    final current = row?.hub;
                    return _tableRow([
                      Checkbox(
                        key: ValueKey('hub-select-$serial'),
                        value: _selected.contains(serial) && _eligible(serial),
                        onChanged: editing && _eligible(serial)
                            ? (checked) => setState(() {
                                if (checked == true) {
                                  _selected.add(serial);
                                } else {
                                  _selected.remove(serial);
                                }
                                _clearError();
                              })
                            : null,
                      ),
                      Text(beds[serial] ?? '미설치'),
                      Text(
                        serial,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        current ?? '보고 없음',
                        style: moved ? const TextStyle(color: _ink) : null,
                      ),
                      Text(
                        moved
                            ? '새 허브에서 확인'
                            : row == null
                            ? '확인 전'
                            : row.online
                            ? '연결됨'
                            : '오프라인',
                        style: const TextStyle(color: _muted),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 7,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _AddressBadge(state: row?.wantedState),
                              if (target != null)
                                Text(
                                  target,
                                  style: const TextStyle(
                                    color: _muted,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                          if (reason != null)
                            Text(
                              reason,
                              style: TextStyle(
                                color: row?.wantedState == 'failed'
                                    ? _red
                                    : _muted,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                      if (_canCancel(row))
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            key: ValueKey('hub-cancel-$serial'),
                            onPressed: editing && !_readFailed
                                ? () => _cancelPending(row!)
                                : null,
                            child: const Text('변경 취소'),
                          ),
                        )
                      else
                        const Text('—', style: TextStyle(color: _muted)),
                    ], index: index);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tableRow(
    List<Widget> children, {
    bool header = false,
    int index = 0,
  }) => Container(
    constraints: BoxConstraints(minHeight: header ? 44 : 53),
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
    decoration: BoxDecoration(
      color: header
          ? const Color(0xFFE3ECFB)
          : index.isEven
          ? Colors.white
          : const Color(0xFFF8FAFD),
      border: const Border(bottom: BorderSide(color: AppColors.cardBorder)),
    ),
    child: DefaultTextStyle.merge(
      style: TextStyle(
        fontSize: 13,
        fontWeight: header ? FontWeight.w800 : FontWeight.w400,
      ),
      child: Row(
        children: [
          SizedBox(width: 44, child: children.first),
          for (final (i, weight) in const [9, 19, 22, 17, 33, 14].indexed)
            Expanded(
              flex: weight,
              child: Padding(
                padding: const EdgeInsets.only(right: 7),
                child: children[i + 1],
              ),
            ),
        ],
      ),
    ),
  );
}

String? _reason(ModuleHubAddress? row) {
  if (row?.wantedState == 'moved') return '옮겨 간 모듈은 새 허브 대시보드에서 확인하세요.';
  if (row?.wantedState == 'pending') return '모듈이 접속하거나 사용 가능해지면 적용합니다.';
  if (row?.wantedState == 'applying') return '새 허브에 연결하는 중입니다. 최대 120초 걸립니다.';
  if (row?.wantedState != 'failed') return null;
  final detail = row?.wantedDetail?.toLowerCase() ?? '';
  if (detail.contains('reverted') ||
      (detail.isEmpty && row?.hubState == 'reverted')) {
    return '새 허브에 연결하지 못해 원래 허브로 돌아왔습니다.';
  }
  if (detail.contains('no answer')) return '모듈이 주소 변경 요청에 응답하지 않았습니다.';
  if (detail.contains('firmware has no hub address support')) {
    return '현재 펌웨어는 허브 주소 변경을 지원하지 않습니다. 펌웨어를 업데이트해 주세요.';
  }
  if (detail.contains('hub_addr_same')) return '모듈이 이미 그 허브 주소를 사용 중입니다.';
  if (detail.contains('hub_addr_busy')) return '모듈이 업데이트 중이라 변경하지 못했습니다.';
  if (detail.contains('hub_addr_trial_pending')) return '모듈이 다른 설정을 시험하는 중입니다.';
  if (detail.contains('hub_addr_store_failed')) {
    return '모듈의 저장 공간이 부족해 주소를 저장하지 못했습니다.';
  }
  return '허브 주소를 바꾸지 못했습니다. 새 허브와 모듈 상태를 확인해 주세요.';
}

class _AddressBadge extends StatelessWidget {
  const _AddressBadge({required this.state});

  final String? state;

  @override
  Widget build(BuildContext context) {
    final (label, ink, fill, icon) = switch (state) {
      'pending' => ('대기', _amber, const Color(0xFFFFF2D8), Icons.schedule),
      'applying' => ('적용 중', _ink, const Color(0xFFE5EEFF), Icons.sync),
      'applied' => (
        '적용됨',
        const Color(0xFF186345),
        const Color(0xFFE0F2E8),
        Icons.check_circle_outline,
      ),
      'moved' => (
        '이동함',
        const Color(0xFF513394),
        const Color(0xFFF0E9FE),
        Icons.arrow_forward,
      ),
      'failed' => ('실패', _red, const Color(0xFFFDEAEA), Icons.error_outline),
      _ => ('변경 없음', _muted, const Color(0xFFEDF1F7), Icons.remove),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: ink),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: ink,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: AppColors.cardBorder),
    ),
    child: child,
  );
}
