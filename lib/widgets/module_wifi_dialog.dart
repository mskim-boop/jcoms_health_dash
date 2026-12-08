import 'dart:async';
import 'dart:convert';

// Uses the same Material widgets as the surrounding dashboard dialogs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../services/hub_client.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';

const _pollInterval = Duration(seconds: 2);
const _muted = Color(0xFF526076);
const _red = Color(0xFFAD2525);
const _blue = AppColors.floorBtnSelected;
const _infoStyle = TextStyle(color: _muted, fontSize: 13, height: 1.5);

bool _inFlight(ModuleWifi? wifi) =>
    wifi?.wantedState == 'pending' || wifi?.wantedState == 'applying';

String? _failureReason(ModuleWifi? wifi) {
  if (wifi?.wantedState != 'failed') return null;
  final detail = wifi?.wantedDetail?.toLowerCase() ?? '';
  if (detail.contains('reverted')) {
    return '허브에 다시 연결하지 못해 이전 Wi-Fi 설정으로 돌아갔습니다.';
  }
  if (detail.contains('no answer')) return '모듈이 설정 적용 요청에 응답하지 않았습니다.';
  if (detail.contains('firmware has no wi-fi list support')) {
    return '현재 펌웨어가 Wi-Fi 목록 설정을 지원하지 않습니다. 펌웨어를 업데이트해 주세요.';
  }
  if (detail.contains('wifi_nets_unknown_password')) {
    return '모듈이 이 Wi-Fi의 암호를 모릅니다. 암호를 입력해 다시 저장해 주세요.';
  }
  return 'Wi-Fi 목록을 적용하지 못했습니다. 설정을 확인해 다시 저장해 주세요.';
}

class _WifiStatus extends StatelessWidget {
  const _WifiStatus(this.wifi);
  final ModuleWifi? wifi;

  @override
  Widget build(BuildContext context) {
    final (label, ink, fill, icon) = switch (wifi?.wantedState) {
      'applied' => (
        '적용됨',
        const Color(0xFF196047),
        const Color(0xFFE3F4ED),
        Icons.check_circle_outline,
      ),
      'applying' => ('적용 중', _blue, const Color(0xFFE5EEFF), Icons.sync),
      'pending' => (
        '대기',
        const Color(0xFF845412),
        const Color(0xFFFFF1D8),
        Icons.schedule,
      ),
      'failed' => ('실패', _red, const Color(0xFFFFE9E7), Icons.error_outline),
      _ => (
        wifi == null ? '알 수 없음' : '목록 없음',
        _muted,
        const Color(0xFFEDF1F7),
        Icons.remove_circle_outline,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(7),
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
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class ModuleWifiSignal extends StatelessWidget {
  const ModuleWifiSignal({super.key, required this.rssi});
  final int? rssi;

  @override
  Widget build(BuildContext context) {
    final value = rssi;
    if (value == null) {
      return const Text('신호 없음', style: TextStyle(color: _muted, fontSize: 12));
    }
    final (level, label, color) = switch (value) {
      >= -60 => (4, '강함', const Color(0xFF217453)),
      >= -70 => (3, '보통', _blue),
      >= -80 => (2, '약함', const Color(0xFF8C5B16)),
      _ => (1, '매우 약함', _red),
    };
    return Semantics(
      label: '신호 $label, $value dBm',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            key: ValueKey('wifi-bars-$level'),
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 1; i <= 4; i++)
                Container(
                  margin: const EdgeInsets.only(right: 2),
                  width: 3,
                  height: 4 + 2.5 * i,
                  decoration: BoxDecoration(
                    color: i <= level ? color : const Color(0xFFD3DAE6),
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 4),
          Text(
            '$value dBm · $label',
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

String _ssid(ModuleWifi? wifi) {
  final ssid = wifi?.ssid;
  return ssid != null && ssid.isNotEmpty ? ssid : '보고 없음';
}

class ModuleWifiSummary extends StatefulWidget {
  const ModuleWifiSummary({
    super.key,
    required this.controller,
    required this.serial,
    required this.bed,
    required this.active,
    required this.enabled,
  });

  final DashboardController controller;
  final String serial;
  final String bed;
  final bool active;
  final bool enabled;

  @override
  State<ModuleWifiSummary> createState() => _ModuleWifiSummaryState();
}

class _ModuleWifiSummaryState extends State<ModuleWifiSummary> {
  Timer? _timer;
  ModuleWifi? _wifi;
  bool _loading = false;
  bool _error = false;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _refresh();
  }

  @override
  void didUpdateWidget(ModuleWifiSummary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) _timer?.cancel();
    if (widget.active && !oldWidget.active) _refresh();
  }

  Future<void> _refresh() async {
    if (!widget.active || _loading || _editing) return;
    _timer?.cancel();
    _loading = true;
    try {
      final wifi = await widget.controller.moduleWifi(widget.serial);
      if (mounted) {
        setState(() {
          _wifi = wifi;
          _error = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      _loading = false;
      if (mounted && widget.active && !_editing && _inFlight(_wifi)) {
        _timer = Timer(_pollInterval, _refresh);
      }
    }
  }

  Future<void> _open() async {
    _editing = true;
    _timer?.cancel();
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ModuleWifiEditor(
        controller: widget.controller,
        serials: [widget.serial],
        targetLabel: '${widget.bed} · ${widget.serial}',
        initial: _wifi,
      ),
    );
    _editing = false;
    if (mounted) _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final why =
        _failureReason(_wifi) ?? (_error ? 'Wi-Fi 상태를 조회하지 못했습니다.' : null);
    final ssid = _ssid(_wifi);
    return Container(
      margin: const EdgeInsets.only(top: 9),
      padding: const EdgeInsets.fromLTRB(9, 7, 5, 5),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F7FC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _wifi?.online == true ? Icons.wifi : Icons.wifi_off,
                size: 14,
                color: _blue,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Tooltip(
                  message:
                      '${_wifi?.online == true ? '현재' : '최근'} Wi-Fi · $ssid',
                  child: Text(
                    ssid,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ModuleWifiSignal(
                rssi: _wifi?.online == true ? _wifi?.rssi : null,
              ),
            ],
          ),
          Row(
            children: [
              _WifiStatus(_wifi),
              const Spacer(),
              TextButton(
                key: const ValueKey('module-wifi-open'),
                onPressed: widget.enabled ? _open : null,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 26),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: const Text('Wi-Fi 설정'),
              ),
            ],
          ),
          if (why != null)
            Tooltip(
              message: why,
              child: Text(
                why,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _wifi?.wantedState == 'failed' ? _red : _muted,
                  fontSize: 11,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NetworkDraft {
  _NetworkDraft([this.initialSsid = '', this.previous = 'keep'])
    : ssid = TextEditingController(text: initialSsid),
      open = previous == 'open';

  final TextEditingController ssid;
  final TextEditingController password = TextEditingController();
  final FocusNode passwordFocus = FocusNode();
  final GlobalKey anchor = GlobalKey();
  final String initialSsid;
  final String previous;
  bool open;
  WifiNetworkInput get input => WifiNetworkInput(
    ssid.text,
    open ? '' : (password.text.isEmpty ? null : password.text),
  );

  void dispose() {
    ssid.dispose();
    password.dispose();
    passwordFocus.dispose();
  }
}

class ModuleWifiEditor extends StatefulWidget {
  const ModuleWifiEditor({
    super.key,
    required this.controller,
    required this.serials,
    required this.targetLabel,
    this.initial,
    this.batch = false,
  });

  final DashboardController controller;
  final List<String> serials;
  final String targetLabel;
  final ModuleWifi? initial;
  final bool batch;

  @override
  State<ModuleWifiEditor> createState() => _ModuleWifiEditorState();
}

class _ModuleWifiEditorState extends State<ModuleWifiEditor> {
  final _form = GlobalKey<FormState>();
  final _rows = <_NetworkDraft>[];
  final _retired = <_NetworkDraft>{};
  Timer? _timer;
  ModuleWifi? _wifi;
  bool _loading = false;
  bool _readFailed = false;
  bool _saving = false;
  bool _confirming = false;
  String? _saveError;
  int _revision = 0;
  bool _scanning = false;
  List<ScannedWifi>? _scanResults;
  String? _scanError;
  String? _scanNotice;
  final _scanScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _wifi = widget.initial;
    if (widget.batch || _wifi != null) _seed(_wifi);
    if (!widget.batch) _refresh();
  }

  void _retire(_NetworkDraft row) {
    _retired.add(row);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_retired.remove(row)) row.dispose();
    });
  }

  void _seed(ModuleWifi? wifi) {
    for (final row in _rows) {
      _retire(row);
    }
    _rows
      ..clear()
      ..addAll(
        wifi?.wantedNetworks.isNotEmpty == true
            ? wifi!.wantedNetworks
                  .take(3)
                  .map((n) => _NetworkDraft(n.ssid, n.password))
            : [_NetworkDraft(wifi?.ssid ?? '')],
      );
  }

  Future<void> _refresh() async {
    if (_loading || _saving || widget.batch) return;
    _timer?.cancel();
    _loading = true;
    final revision = _revision;
    try {
      final wifi = await widget.controller.moduleWifi(widget.serials.single);
      if (mounted && revision == _revision) {
        setState(() {
          if (_rows.isEmpty) _seed(wifi);
          _wifi = wifi;
          _readFailed = false;
        });
      }
    } catch (_) {
      if (mounted && revision == _revision) setState(() => _readFailed = true);
    } finally {
      _loading = false;
      _schedule();
    }
  }

  void _schedule() {
    if (!mounted || _saving || widget.batch) return;
    _timer?.cancel();
    if (_inFlight(_wifi)) _timer = Timer(_pollInterval, _refresh);
  }

  bool _validSsid(String value) =>
      value.isNotEmpty &&
      utf8.encode(value).length <= 32 &&
      !value.contains(RegExp(r'[\x00\r\n]'));

  String _scanErrorMessage(StateError error) {
    final message = error.message.toString();
    final scanCode = RegExp(
      r'\bWIFI_SCAN_(?:BUSY|FAILED)\b',
    ).firstMatch(message);
    if (scanCode != null) {
      return HubClient.explainHubError(scanCode[0]!) ??
          'Wi-Fi 검색에 실패했습니다. 잠시 뒤 다시 검색해 주세요.';
    }
    if (message.startsWith('허브 요청 실패') || !RegExp('[가-힣]').hasMatch(message)) {
      return 'Wi-Fi 검색에 실패했습니다. 잠시 뒤 다시 검색해 주세요.';
    }
    return message;
  }

  Future<void> _scan() async {
    if (widget.batch || _scanning || _saving) return;
    setState(() {
      _scanning = true;
      _scanResults = null;
      _scanError = null;
      _scanNotice = null;
    });
    try {
      final matches = await widget.controller.scanModuleWifi(
        widget.serials.single,
      );
      if (!mounted) return;
      // Several access points can broadcast the same SSID. Keep the strongest,
      // since a saved setting is identified by SSID, not the access point.
      final seen = <String>{};
      setState(
        () => _scanResults = [
          for (final network in matches)
            if (_validSsid(network.ssid) && seen.add(network.ssid)) network,
        ],
      );
    } on StateError catch (error) {
      if (mounted) {
        setState(() => _scanError = _scanErrorMessage(error));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _scanError = 'Wi-Fi 검색 결과를 받지 못했습니다. 잠시 뒤 다시 검색해 주세요.');
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  void _chooseNetwork(ScannedWifi network) {
    if (_saving || _wifi?.wantedState == 'applying') return;
    if (_rows.any((row) => row.ssid.text == network.ssid)) {
      setState(() => _scanNotice = '이미 목록에 있는 Wi-Fi입니다.');
      return;
    }
    final blank = _rows.indexWhere((row) => row.ssid.text.isEmpty);
    if (blank < 0 && _rows.length >= 3) {
      setState(
        () => _scanNotice = '최대 3개까지 추가할 수 있습니다. 기존 행을 삭제하거나 비운 뒤 다시 선택해 주세요.',
      );
      return;
    }
    final index = blank >= 0 ? blank : _rows.length;
    final row = blank >= 0 ? _rows[blank] : _NetworkDraft();
    setState(() {
      if (blank < 0) _rows.add(row);
      row.ssid.text = network.ssid;
      row.password.clear();
      row.open = !network.secured;
      _scanNotice = '${index + 1}순위에 추가했습니다. 저장하기 전에는 모듈에 적용되지 않습니다.';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_rows.contains(row)) return;
      final target = row.anchor.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
      if (network.secured && row.passwordFocus.canRequestFocus) {
        row.passwordFocus.requestFocus();
      }
    });
  }

  String? _validateSsid(String? text) {
    final value = text ?? '';
    if (!_validSsid(value)) {
      return 'SSID는 1~32바이트로 입력해 주세요.';
    }
    if (_rows.where((row) => row.ssid.text == value).length > 1) {
      return '같은 SSID는 한 번만 추가할 수 있습니다.';
    }
    return null;
  }

  String? _validatePassword(_NetworkDraft row, String? text) {
    final value = text ?? '';
    if (row.open ||
        value.isEmpty ||
        RegExp(r'^[\x20-\x7e]{8,63}$').hasMatch(value) ||
        RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value)) {
      return null;
    }
    return '영문·숫자·기호 8~63자 또는 64자리 16진수를 입력해 주세요.';
  }

  Future<void> _save() async {
    if (_saving ||
        _confirming ||
        _wifi?.wantedState == 'applying' ||
        !(_form.currentState?.validate() ?? false)) {
      return;
    }
    FocusScope.of(context).unfocus();
    _confirming = true;
    final yes = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.wifi_protected_setup, color: _blue),
        title: const Text('Wi-Fi 설정을 저장할까요?'),
        content: SizedBox(
          width: 450,
          child: Text(
            '${widget.targetLabel}에 Wi-Fi ${_rows.length}개를 순서대로 저장합니다.\n\n'
            '모듈이 재시작하는 동안 해당 침대의 측정이 1~2분 끊길 수 있습니다. '
            '120초 안에 허브에 다시 연결되지 않으면 이전 Wi-Fi 설정으로 자동 복귀합니다.\n\n'
            '꺼진 모듈은 다음에 연결될 때 적용됩니다.',
            style: _infoStyle,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const ValueKey('wifi-confirm-save'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('저장하고 적용'),
          ),
        ],
      ),
    );
    _confirming = false;
    if (!mounted || yes != true || _wifi?.wantedState == 'applying') return;
    _timer?.cancel();
    _revision++;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final result = await widget.controller.setModuleWifi(
        widget.serials,
        _rows.map((r) => r.input).toList(),
      );
      if (!mounted) return;
      if (widget.batch) {
        // Allow the route to pop after the in-flight save guard is removed.
        setState(() => _saving = false);
        Navigator.pop(context, result);
        return;
      }
      final wifi = result
          .where((item) => item.serial == widget.serials.single)
          .firstOrNull;
      setState(() {
        _wifi = wifi ?? _wifi;
        if (wifi != null) {
          _seed(wifi);
        } else {
          for (final row in _rows) {
            row.password.clear();
          }
        }
      });
      if (wifi == null) _saveError = '저장 응답에서 모듈 상태를 확인하지 못했습니다.';
    } catch (_) {
      if (mounted) {
        setState(() => _saveError = '저장 결과를 확인하지 못했습니다. 허브 연결과 입력을 확인해 주세요.');
      }
    } finally {
      if (mounted && _saving) {
        setState(() => _saving = false);
        if (!widget.batch) {
          if (_saveError != null) {
            unawaited(_refresh());
          } else {
            _schedule();
          }
        }
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final row in [..._rows, ..._retired]) {
      row.dispose();
    }
    _retired.clear();
    _scanScroll.dispose();
    super.dispose();
  }

  Widget _row(_NetworkDraft row, int i, bool enabled) {
    void move(int offset) => setState(() {
      _rows.removeAt(i);
      _rows.insert(i + offset, row);
    });
    final previous = switch (row.previous) {
      'set' => '저장됨',
      'open' => '없음',
      _ => '유지',
    };
    return DecoratedBox(
      key: row.anchor,
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: AppColors.cardBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13, 7, 13, 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  '${i + 1}순위',
                  style: const TextStyle(
                    color: _blue,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 10),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: row.ssid,
                  builder: (_, value, _) => Text(
                    '암호 상태 · ${row.open
                        ? '없음'
                        : value.text == row.initialSsid
                        ? previous
                        : '유지'}',
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '위로',
                  onPressed: enabled && i > 0 ? () => move(-1) : null,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.arrow_upward, size: 19),
                ),
                IconButton(
                  tooltip: '아래로',
                  onPressed: enabled && i + 1 < _rows.length
                      ? () => move(1)
                      : null,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.arrow_downward, size: 19),
                ),
                IconButton(
                  tooltip: '삭제',
                  onPressed: enabled && _rows.length > 1
                      ? () => setState(() => _retire(_rows.removeAt(i)))
                      : null,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.delete_outline, size: 19),
                ),
              ],
            ),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 220,
                  child: TextFormField(
                    key: ValueKey('wifi-ssid-$i'),
                    enabled: enabled,
                    controller: row.ssid,
                    onChanged: widget.batch
                        ? null
                        : (_) => setState(() => _scanNotice = null),
                    decoration: const InputDecoration(
                      labelText: 'SSID',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    validator: _validateSsid,
                  ),
                ),
                SizedBox(
                  width: 255,
                  child: TextFormField(
                    key: ValueKey('wifi-password-$i'),
                    enabled: enabled && !row.open,
                    controller: row.password,
                    focusNode: row.passwordFocus,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    smartDashesType: SmartDashesType.disabled,
                    smartQuotesType: SmartQuotesType.disabled,
                    decoration: const InputDecoration(
                      labelText: '암호',
                      hintText: '비우면 기존 암호 유지',
                      isDense: true,
                      border: OutlineInputBorder(),
                      errorMaxLines: 2,
                    ),
                    validator: (value) => _validatePassword(row, value),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      key: ValueKey('wifi-open-$i'),
                      value: row.open,
                      onChanged: enabled
                          ? (value) => setState(() {
                              row.open = value ?? false;
                              if (row.open) row.password.clear();
                            })
                          : null,
                    ),
                    const Text('암호 없음'),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !_saving && _wifi?.wantedState != 'applying';
    final failure = _failureReason(_wifi);
    return PopScope(
      canPop: !_saving,
      child: _WifiDialog(
        width: widget.batch ? 790 : 1180,
        title: widget.batch ? 'Wi-Fi 목록 일괄 설정' : 'Wi-Fi 설정',
        subtitle: widget.targetLabel,
        footer: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('닫기'),
          ),
          FilledButton.icon(
            key: const ValueKey('wifi-save'),
            onPressed: enabled && _rows.isNotEmpty ? _save : null,
            icon: _saving
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check, size: 18),
            label: Text(_saving ? '저장 중…' : '저장'),
          ),
        ],

        body: LayoutBuilder(
          builder: (context, size) {
            final sideBySide = !widget.batch && size.maxWidth >= 1020;
            final scanner = _WifiScanPanel(
              controller: _scanScroll,
              busy: _scanning,
              enabled: enabled && _rows.isNotEmpty,
              error: _scanError,
              notice: _scanNotice,
              results: _scanResults,
              currentSsid: _wifi?.online == true ? _wifi?.ssid : null,
              addedSsids: {for (final row in _rows) row.ssid.text},
              onScan: _scan,
              onSelect: _chooseNetwork,
            );
            final editor = SingleChildScrollView(
              key: const ValueKey('wifi-editor-scroll'),
              padding: EdgeInsets.fromLTRB(24, 16, sideBySide ? 16 : 24, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!widget.batch && _wifi != null)
                    _Tile(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 12,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _WifiStatus(_wifi),
                              Text(
                                '${_wifi?.online == true ? '현재' : '최근'} Wi-Fi · ${_ssid(_wifi)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              ModuleWifiSignal(
                                rssi: _wifi?.online == true
                                    ? _wifi?.rssi
                                    : null,
                              ),
                            ],
                          ),
                          if (failure != null)
                            Text(
                              failure,
                              style: const TextStyle(color: _red, fontSize: 13),
                            ),
                          if (_wifi?.wantedState == 'pending')
                            const Text('모듈이 접속하면 적용합니다.', style: _infoStyle),
                          if (_wifi?.wantedState == 'applying')
                            const Text(
                              '새 Wi-Fi로 재시작한 모듈이 허브에 다시 연결되기를 기다리는 중입니다.',
                              style: _infoStyle,
                            ),
                        ],
                      ),
                    ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      '최대 3개를 순서대로 시도합니다. 연결하지 못하면 다음 Wi-Fi로 넘어갑니다. 암호를 비우면 기존 암호를 유지합니다.\n'
                      '병원 Wi-Fi 암호가 바뀌기 전에 별도 예비 Wi-Fi를 추가해 두면 현장 케이블 작업을 피할 수 있습니다. '
                      '적용에 실패한 목록은 수정하여 다시 저장할 때까지 재시도하지 않습니다.',
                      style: _infoStyle,
                    ),
                  ),
                  if (_readFailed)
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Wi-Fi 상태를 조회하지 못했습니다.',
                            style: TextStyle(color: _red),
                          ),
                        ),
                        TextButton(
                          onPressed: _refresh,
                          child: const Text('다시 조회'),
                        ),
                      ],
                    ),
                  if (_rows.isEmpty && !_readFailed)
                    const LinearProgressIndicator(),
                  if (_saveError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _saveError!,
                        style: const TextStyle(color: _red),
                      ),
                    ),
                  Form(
                    key: _form,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < _rows.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
                          _row(_rows[i], i, enabled),
                        ],
                        if (_rows.isNotEmpty)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              key: const ValueKey('wifi-add'),
                              onPressed: enabled && _rows.length < 3
                                  ? () => setState(() {
                                      _rows.add(_NetworkDraft());
                                      _scanNotice = null;
                                    })
                                  : null,
                              icon: const Icon(Icons.add, size: 18),
                              label: Text('Wi-Fi 추가 (${_rows.length}/3)'),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!widget.batch && !sideBySide) ...[
                    const SizedBox(height: 12),
                    SizedBox(height: 360, child: scanner),
                  ],
                ],
              ),
            );
            if (!sideBySide) return editor;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: editor),
                SizedBox(
                  width: 372,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 16, 24, 16),
                    child: scanner,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<void> showModuleWifiBatch(
  BuildContext context,
  DashboardController controller,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => ModuleWifiBatchDialog(controller: controller),
);

class ModuleWifiBatchDialog extends StatefulWidget {
  const ModuleWifiBatchDialog({super.key, required this.controller});
  final DashboardController controller;

  @override
  State<ModuleWifiBatchDialog> createState() => _ModuleWifiBatchDialogState();
}

class _ModuleWifiBatchDialogState extends State<ModuleWifiBatchDialog> {
  final _selected = <String>{};
  Map<String, ModuleWifi>? _bySerial;
  late final Timer _timer;
  bool _error = false;
  bool _loading = false;
  bool _editing = false;
  bool _refreshQueued = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(_pollInterval, (_) => _refresh());
  }

  Future<void> _refresh() async {
    if (_loading) {
      _refreshQueued = true;
      return;
    }
    _loading = true;
    final revision = _revision;
    try {
      final wifi = await widget.controller.allModuleWifi();
      if (mounted && revision == _revision) {
        setState(() {
          _bySerial = {for (final item in wifi) item.serial: item};
          _error = false;
        });
      }
    } catch (_) {
      if (mounted && revision == _revision) setState(() => _error = true);
    } finally {
      _loading = false;
      if (mounted && _refreshQueued) {
        _refreshQueued = false;
        unawaited(_refresh());
      }
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _apply(List<String> serials) async {
    _editing = true;
    final result = await showDialog<List<ModuleWifi>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ModuleWifiEditor(
        controller: widget.controller,
        serials: serials,
        targetLabel: '선택한 모듈 ${serials.length}대',
        batch: true,
      ),
    );
    _editing = false;
    if (!mounted) return;
    if (result != null) {
      _revision++;
      setState(() {
        _bySerial = {
          ...?_bySerial,
          for (final wifi in result) wifi.serial: wifi,
        };
        _selected.removeAll(serials);
      });
    }
    unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final beds = {
      for (final module in widget.controller.modules)
        module.serial: module.label,
    };
    final serials = {...beds.keys, ...?_bySerial?.keys}.toList()..sort();
    final available = serials
        .where(
          (s) => _bySerial != null && _bySerial?[s]?.wantedState != 'applying',
        )
        .toList();
    final selected = available.where(_selected.contains).toList();
    final all = available.isNotEmpty && selected.length == available.length;
    return _WifiDialog(
      width: 1050,
      title: '모듈 Wi-Fi',
      subtitle: '상태는 2초마다 갱신됩니다. 모듈을 선택하면 같은 Wi-Fi 목록을 적용할 수 있습니다.',
      footer: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
        FilledButton.icon(
          key: const ValueKey('wifi-batch-apply'),
          onPressed: selected.isEmpty || _editing
              ? null
              : () => _apply(selected),
          icon: const Icon(Icons.playlist_add_check, size: 20),
          label: Text('선택한 ${selected.length}대에 적용'),
        ),
      ],
      body: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_bySerial == null && !_error) const LinearProgressIndicator(),
            if (_error)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Wi-Fi 상태를 조회하지 못했습니다. 연결을 다시 확인하는 중입니다.',
                  style: TextStyle(color: _red),
                ),
              ),
            if (serials.isEmpty && _bySerial != null)
              const Center(child: Text('허브에 등록된 모듈이 없습니다.')),
            if (serials.isNotEmpty)
              Expanded(
                child: LayoutBuilder(
                  builder: (context, size) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: size.maxWidth.clamp(800.0, double.infinity),
                      child: Column(
                        children: [
                          _tableRow(
                            Checkbox(
                              key: const ValueKey('wifi-select-all'),
                              value: selected.isNotEmpty && !all ? null : all,
                              tristate: true,
                              onChanged: available.isEmpty
                                  ? null
                                  : (_) => setState(() {
                                      if (all) {
                                        _selected.removeAll(available);
                                      } else {
                                        _selected.addAll(available);
                                      }
                                    }),
                            ),
                            const Text('침대'),
                            const Text('시리얼'),
                            const Text('현재 Wi-Fi'),
                            const Text('신호'),
                            const Text('목록 상태'),
                            header: true,
                          ),
                          Expanded(
                            child: ListView.builder(
                              itemCount: serials.length,
                              itemBuilder: (context, i) {
                                final serial = serials[i];
                                final wifi = _bySerial?[serial];
                                final failure = _failureReason(wifi);
                                return _tableRow(
                                  Checkbox(
                                    key: ValueKey('wifi-select-$serial'),
                                    value:
                                        _selected.contains(serial) &&
                                        available.contains(serial),
                                    onChanged: available.contains(serial)
                                        ? (checked) => setState(() {
                                            if (checked == true) {
                                              _selected.add(serial);
                                            } else {
                                              _selected.remove(serial);
                                            }
                                          })
                                        : null,
                                  ),
                                  Text(beds[serial] ?? '미설치'),
                                  Text(
                                    serial,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    wifi?.online == false && wifi?.ssid != null
                                        ? '${_ssid(wifi)} · 오프라인'
                                        : _ssid(wifi),
                                  ),
                                  ModuleWifiSignal(
                                    rssi: wifi?.online == true
                                        ? wifi?.rssi
                                        : null,
                                  ),
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _WifiStatus(wifi),
                                      if (failure != null)
                                        Text(
                                          failure,
                                          style: const TextStyle(
                                            color: _red,
                                            fontSize: 12,
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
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

  Widget _tableRow(
    Widget check,
    Widget bed,
    Widget serial,
    Widget ssid,
    Widget signal,
    Widget status, {
    bool header = false,
  }) => Container(
    constraints: const BoxConstraints(minHeight: 48),
    decoration: BoxDecoration(
      color: header ? const Color(0xFFE5EDFA) : Colors.white,
      border: const Border(bottom: BorderSide(color: AppColors.cardBorder)),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
    child: DefaultTextStyle.merge(
      style: TextStyle(
        fontWeight: header ? FontWeight.w800 : FontWeight.w400,
        fontSize: 13,
      ),
      child: Row(
        children: [
          SizedBox(width: 44, child: check),
          Expanded(flex: 11, child: bed),
          Expanded(flex: 21, child: serial),
          Expanded(flex: 22, child: ssid),
          Expanded(flex: 19, child: signal),
          Expanded(flex: 27, child: status),
        ],
      ),
    ),
  );
}

class _WifiScanPanel extends StatelessWidget {
  const _WifiScanPanel({
    required this.controller,
    required this.busy,
    required this.enabled,
    required this.error,
    required this.notice,
    required this.results,
    required this.currentSsid,
    required this.addedSsids,
    required this.onScan,
    required this.onSelect,
  });

  final ScrollController controller;
  final bool busy;
  final bool enabled;
  final String? error;
  final String? notice;
  final List<ScannedWifi>? results;
  final String? currentSsid;
  final Set<String> addedSsids;
  final VoidCallback onScan;
  final ValueChanged<ScannedWifi> onSelect;

  Widget _tag(String label, Color ink, Color bg) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w700),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final items = results;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: AppColors.cardBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.wifi_find, color: _blue, size: 20),
                    SizedBox(width: 7),
                    Text(
                      '모듈 주변 Wi-Fi',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  '모듈이 설치된 자리에서 검색합니다. 검색 중에도 측정은 계속됩니다.',
                  style: _infoStyle,
                ),
                const SizedBox(height: 7),
                FilledButton.tonalIcon(
                  key: const ValueKey('wifi-scan'),
                  onPressed: busy || !enabled ? null : onScan,
                  icon: Icon(
                    error != null || items != null
                        ? Icons.refresh
                        : Icons.search,
                    size: 18,
                  ),
                  label: Text(
                    busy
                        ? '검색 중…'
                        : error != null || items != null
                        ? '다시 검색'
                        : '주변 Wi-Fi 검색',
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.cardBorder),
          if (busy)
            const Padding(
              padding: EdgeInsets.all(14),
              child: Column(
                key: ValueKey('wifi-scan-progress'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LinearProgressIndicator(),
                  SizedBox(height: 8),
                  Text('주변 Wi-Fi를 검색 중입니다. 약 5초 걸립니다.', style: _infoStyle),
                ],
              ),
            )
          else if (error != null)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error!,
                  key: const ValueKey('wifi-scan-error'),
                  style: const TextStyle(
                    color: _red,
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              ),
            )
          else if (items == null)
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                '검색한 Wi-Fi를 선택하면 설정 목록에 추가할 수 있습니다. SSID를 직접 입력해도 됩니다.',
                style: _infoStyle,
              ),
            )
          else if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                '검색된 Wi-Fi가 없습니다. 다시 검색하거나 SSID를 직접 입력해 주세요.',
                style: _infoStyle,
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 5),
              child: Text(
                '검색 결과 ${items.length}개 · 신호가 강한 순서',
                style: _infoStyle,
              ),
            ),
            if (notice != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    notice!,
                    key: const ValueKey('wifi-scan-notice'),
                    style: const TextStyle(
                      color: _blue,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: Scrollbar(
                controller: controller,
                child: ListView.separated(
                  key: const ValueKey('wifi-scan-results'),
                  controller: controller,
                  itemCount: items.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: AppColors.cardBorder),
                  itemBuilder: (context, i) {
                    final network = items[i];
                    return InkWell(
                      key: ValueKey('wifi-scan-result-${network.ssid}'),
                      onTap: enabled ? () => onSelect(network) : null,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    network.ssid,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                ModuleWifiSignal(rssi: network.rssi),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Icon(
                                  network.secured
                                      ? Icons.lock_outline
                                      : Icons.lock_open,
                                  color: _muted,
                                  size: 13,
                                ),
                                Text(
                                  network.secured ? '보안' : '암호 없음',
                                  style: const TextStyle(
                                    color: _muted,
                                    fontSize: 11,
                                  ),
                                ),
                                if (network.ssid == currentSsid)
                                  _tag(
                                    '연결 중',
                                    const Color(0xFF196047),
                                    const Color(0xFFE3F4ED),
                                  ),
                                if (addedSsids.contains(network.ssid))
                                  _tag(
                                    '목록에 있음',
                                    _blue,
                                    const Color(0xFFE5EEFF),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(
      color: const Color(0xFFF0F5FE),
      borderRadius: BorderRadius.circular(9),
    ),
    child: child,
  );
}

class _WifiDialog extends StatelessWidget {
  const _WifiDialog({
    required this.width,
    required this.title,
    required this.subtitle,
    required this.body,
    required this.footer,
  });
  final double width;
  final String title;
  final String subtitle;
  final Widget body;
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: AppColors.pageBg,
    insetPadding: const EdgeInsets.all(18),
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      width: width,
      height: 725,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 17, 24, 15),
              child: Row(
                children: [
                  const Icon(Icons.wifi, color: _blue, size: 27),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(subtitle, style: _infoStyle),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1, color: AppColors.cardBorder),
          Expanded(child: body),
          const Divider(height: 1, color: AppColors.cardBorder),
          ColoredBox(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 9),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  for (final action in footer) ...[
                    const SizedBox(width: 8),
                    action,
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
