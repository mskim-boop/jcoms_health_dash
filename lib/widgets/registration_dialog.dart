import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/bed.dart';
import '../models/monitor_settings.dart';
import '../services/hub_client.dart';
import '../state/dashboard_controller.dart';
import '../theme/app_theme.dart';
import 'bed_zone_plan.dart';
import 'module_wifi_dialog.dart';

part 'layout_preset_dialog.dart';

/// Patient and installation details are saved separately; learning applies its own profile.
Future<void> showBedRegistrationDialog(BuildContext context, Bed bed) async {
  final message = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => BedSettingsDialog(
      bed: bed,
      controller: context.read<DashboardController>(),
    ),
  );
  if (context.mounted && message != null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

class BedSettingsDialog extends StatefulWidget {
  const BedSettingsDialog({
    super.key,
    required this.bed,
    required this.controller,
  });

  final Bed bed;
  final DashboardController controller;

  @override
  State<BedSettingsDialog> createState() => _BedSettingsDialogState();
}

const _bloodTypes = ['A+', 'A-', 'B+', 'B-', 'O+', 'O-', 'AB+', 'AB-'];
const _manual = '__manual__';

class _BedSettingsDialogState extends State<BedSettingsDialog>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  final _patientForm = GlobalKey<FormState>();
  final _installForm = GlobalKey<FormState>();
  bool _saving = false;
  String? _error;

  // 사용자 설정
  late final _name = _text(widget.bed.isVacant ? '' : widget.bed.name);
  late final _patientId = _text(widget.bed.patientId);
  late final _age = _text(widget.bed.age);
  late final _disease = _text(widget.bed.disease);
  late final _notes = _text(widget.bed.notes);
  late String _gender = _clean(widget.bed.gender);
  late String _blood = _clean(widget.bed.bloodType);

  // Installation draft and its last saved values.
  late String _currentSerial =
      widget.controller.moduleSerial(widget.bed.label) ?? '';
  late ModuleInstallation? _installed = widget.controller.moduleInstallation(
    widget.bed.label,
  );
  late String _module = _currentSerial;
  final _manualSerial = TextEditingController();
  late final _height = _text(_number(_installed?.heightCm));
  int _installationRevision = 0;
  String? _installFeedback;
  String get _draftSerial =>
      _module == _manual ? _manualSerial.text.trim() : _module;
  bool get _installationChanged =>
      _draftSerial != _currentSerial ||
      (_draftSerial.isNotEmpty &&
          _range(0, 1000)(_height.text.trim()) != null) ||
      (_draftSerial.isNotEmpty &&
          double.tryParse(_height.text.trim()) != _installed?.heightCm);

  // The editable draft only becomes active after successful empty-room learning.
  BedZone _profileZone = BedZone.defaults;
  BedZone _zone = BedZone.defaults;
  bool _zoneOverview = false;

  int _planRevision = 0;
  final _heightSliderFocus = FocusNode(debugLabel: '침대 높이');
  final _heightKeys = <LogicalKeyboardKey>{};

  bool _heightSliderActive = false;
  Timer? _heightPreviewPulse;
  bool get _previewHeight =>
      _heightSliderActive ||
      _heightKeys.isNotEmpty ||
      _heightPreviewPulse != null;
  double? _profileHeight;
  LearnStatus? _learn;
  String? _learnError;
  bool _loadingLearn = false;
  Timer? _learnPoll;

  bool get _learning => _learn?.running ?? false;

  @override
  void initState() {
    super.initState();
    _heightSliderFocus.addListener(_clearHeightKeysOnBlur);
    FocusManager.instance.addEarlyKeyEventHandler(_heightKeyEvent);
    if (_live && _currentSerial.isNotEmpty) {
      _loadingLearn = true;
      _loadLearn();
    }
  }

  Future<void> _loadLearn({bool keepDraft = false}) async {
    try {
      final r = await widget.controller.learnStatus(_currentSerial);
      if (!mounted) return;
      setState(() {
        _loadProfileGeometry(r.geometry);
        if (!keepDraft) {
          _zone = _profileZone;
          _planRevision++;
        }
        _learn = r.job;
        _learnError = null;
        _loadingLearn = false;
      });
      if (_learning) _pollLearn();
    } catch (error) {
      if (mounted) {
        setState(() {
          _learnError = _message(error);
          _loadingLearn = false;
        });
      }
    }
  }

  void _loadProfileGeometry(Map<String, double>? geometry) {
    if (geometry == null) return;
    final height = geometry['height'];
    _profileHeight = (height?.isFinite ?? false) ? height : null;
    _profileZone = BedZone.fromGeometry(geometry);
  }

  static String _message(Object error) =>
      error is StateError ? error.message : '허브에 연결하지 못했습니다.';

  void _pollLearn() {
    _learnPoll?.cancel();
    _learnPoll = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_checkingLearn) return;
      _checkingLearn = true;
      try {
        final r = await widget.controller.learnStatus(_currentSerial);
        if (!mounted) return;
        setState(() {
          _learn = r.job;
          if (r.job?.done ?? false) _loadProfileGeometry(r.geometry);
        });
        if (!_learning) {
          _learnPoll?.cancel();
          if (_learn?.done ?? false) {
            await widget.controller.refreshModules();
            if (mounted) setState(() {});
          }
        }
      } catch (_) {
        // Keep polling; the hub may be busy learning.
      } finally {
        _checkingLearn = false;
      }
    });
  }

  Future<void> _startLearn() async {
    if (_busy ||
        _loadingLearn ||
        _learnBlocker != null ||
        !_validateInstallation()) {
      return;
    }
    final height = _radarHeight;
    final geometry = <String, double>{'height': ?height, ..._zone.toGeometry()};
    if (!await _confirm(
      '빈방 학습',
      '시작하면 8초 안에 감지 구역(침대 주변)에서 모두 나가 주세요.\n'
          '그다음 10초 동안 빈방을 기록하고 학습합니다. 이 동안 문을 닫고 움직이지 않게 해 주세요.\n\n'
          '레이더 높이 ${height == null ? '-' : _number(height)} m 기준으로 학습하고, '
          '끝나면 새 프로필로 바로 계산합니다. 이전 프로필은 설치 기록에 남습니다.',
      '학습 시작',
    )) {
      return;
    }
    if (!mounted || _busy || _learnBlocker != null) return;
    setState(() {
      _learnError = null;
      _startingLearn = true;
    });
    try {
      final job = await widget.controller.startLearn(_currentSerial, geometry);
      if (!mounted) return;
      setState(() => _learn = job);
      _pollLearn();
    } catch (error) {
      if (mounted) setState(() => _learnError = _message(error));
    } finally {
      if (mounted) setState(() => _startingLearn = false);
    }
  }

  static String _clean(String? v) =>
      v == null || v.trim() == '-' ? '' : v.trim();
  static TextEditingController _text(String? v) =>
      TextEditingController(text: _clean(v));
  static String _number(double? v) => v == null
      ? ''
      : v == v.roundToDouble()
      ? v.toInt().toString()
      : v.toString();

  double? get _radarHeight {
    final cm = double.tryParse(_height.text.trim());
    return cm == null ? _profileHeight : cm / 100;
  }

  bool get _live => widget.controller.isLive;

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_heightKeyEvent);
    _heightSliderFocus.dispose();
    _heightPreviewPulse?.cancel();
    _tabs.dispose();
    _patientScroll.dispose();
    _learnScroll.dispose();
    _learnPoll?.cancel();
    for (final c in [
      _name,
      _patientId,
      _age,
      _disease,
      _notes,
      _manualSerial,
      _height,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation, String done) async {
    if (!mounted || _busy) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await operation();
      if (mounted) Navigator.pop(context, done);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is StateError
            ? error.message
            : '저장하지 못했습니다. 다시 시도해 주세요.';
        _saving = false;
      });
    }
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  // ---- 저장 ----
  void _savePatient() {
    if (!_patientForm.currentState!.validate()) return;
    String v(TextEditingController c) =>
        c.text.trim().isEmpty ? '-' : c.text.trim();
    final bed = widget.bed;
    _run(
      () => widget.controller.saveAssignment(
        Bed(
          room: bed.room,
          bedNo: bed.bedNo,
          name: v(_name),
          patientId: _patientId.text.trim().isEmpty
              ? null
              : _patientId.text.trim(),
          age: v(_age),
          gender: _gender.isEmpty ? '-' : _gender,
          bloodType: _blood.isEmpty ? '-' : _blood,
          disease: v(_disease),
          notes: v(_notes),
        ),
      ),
      '환자 정보를 저장했습니다.',
    );
  }

  bool _validateInstallation() =>
      _installForm.currentState?.validate() ?? false;

  Future<void> _saveInstallation() async {
    if (!_live || _busy || _loadingLearn || !_validateInstallation()) return;
    final serial = _draftSerial;
    if (!_installationChanged) {
      setState(() {
        _error = null;
        _installFeedback = '변경된 설치 정보가 없습니다.';
      });
      return;
    }
    if (serial.isEmpty) {
      await _uninstall();
      return;
    }
    await _persistInstallation(
      serial,
      _ceilingInstallation(
        widget.controller.moduleInstallation(widget.bed.label) ?? _installed,
        double.tryParse(_height.text.trim()),
      ),
    );
  }

  Future<void> _persistInstallation(
    String serial,
    ModuleInstallation? proposed,
  ) async {
    if (!mounted || _busy || _loadingLearn) return;
    setState(() {
      _saving = true;
      _error = null;
      _installFeedback = null;
    });
    try {
      final controller = widget.controller;
      await controller.assignModule(widget.bed, serial, proposed);
      if (!mounted) return;
      final changedModule = _currentSerial != serial;
      final reported = controller.moduleSerial(widget.bed.label) == serial
          ? controller.moduleInstallation(widget.bed.label)
          : null;
      setState(() {
        _currentSerial = _module = serial;
        _installationRevision++;
        _installed = (reported?.sameValues(proposed) ?? false)
            ? reported
            : proposed;
        _height.text = _number(proposed?.heightCm);
        _manualSerial.clear();
        _saving = false;
        _learnPoll?.cancel();
        _learn = null;
        _learnError = null;
        _loadingLearn = serial.isNotEmpty;
        if (changedModule) {
          _profileHeight = null;
          _profileZone = BedZone.defaults;
        }
        _installFeedback = serial.isEmpty ? '모듈 설치를 해제했습니다.' : '설치 정보를 저장했습니다.';
      });
      if (serial.isNotEmpty) await _loadLearn(keepDraft: true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is StateError
            ? error.message
            : '저장하지 못했습니다. 다시 시도해 주세요.';
        _saving = false;
      });
    }
  }

  // Legacy metadata is preserved. Comparing normalized values avoids creating
  // history just because an older record has no mount code.
  static ModuleInstallation _ceilingInstallation(
    ModuleInstallation? current,
    double? height,
  ) => ModuleInstallation(
    heightCm: height,
    mount: 'ceiling',
    tiltDeg: current?.tiltDeg,
    distanceCm: current?.distanceCm,
    position: current?.position,
    installer: current?.installer,
    note: current?.note,
  );

  Future<void> _clearPatient() async {
    if (await _confirm('환자 배정 해제', '이 베드를 미배정 상태로 변경할까요?', '배정 해제')) {
      final bed = widget.bed;
      await _run(
        () => widget.controller.saveAssignment(Bed.empty(bed.room, bed.bedNo)),
        '환자 배정을 해제했습니다.',
      );
    }
  }

  Future<void> _uninstall() async {
    if (_busy || _loadingLearn || _currentSerial.isEmpty) return;
    if (await _confirm(
      '모듈 설치 해제',
      '$_currentSerial 모듈의 설치를 끝낼까요? 설치 기록은 남습니다.',
      '설치 해제',
    )) {
      await _persistInstallation('', null);
    }
  }

  // ---- 화면 ----
  static const _muted = AppColors.textSecondary;
  static const _blueTint = AppColors.tintSurface;
  static const _greenInk = AppColors.statusGreen;
  static const _redInk = AppColors.statusRed;
  static const _amberInk = AppColors.statusOrange;
  static const _patientTab = 0;
  static const _learningTab = 1;
  static const _gap = SizedBox(height: 12);
  static const _small = TextStyle(color: _muted, fontSize: 13, height: 1.45);
  static const _label = TextStyle(
    color: AppColors.textPrimary,
    fontSize: 13,
    fontWeight: FontWeight.w700,
  );

  int _selectedTab = _patientTab;
  bool _startingLearn = false;
  bool _checkingLearn = false;
  bool get _learningBlocked => _startingLearn || _learning;
  bool get _busy => _saving || _learningBlocked;

  final _patientScroll = ScrollController();
  final _learnScroll = ScrollController();

  HubModule? get _currentModule => widget.controller.modules
      .where((m) => m.serial == _currentSerial && m.label == widget.bed.label)
      .firstOrNull;

  String? get _learnBlocker {
    if (!_live) return '전체 설정에서 "실시간 레이더 데이터"를 켜 주세요.';
    if (_installationChanged) return '설치 정보를 먼저 저장해 주세요.';
    if (_currentSerial.isEmpty) return '모듈을 설치하고 저장한 뒤 학습할 수 있습니다.';
    if (!(_currentModule?.online ?? false)) {
      return '현재 모듈이 데이터를 수신 중일 때 학습할 수 있습니다.';
    }
    return null;
  }

  void _selectTab(int value) {
    if (_selectedTab == value) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _selectedTab = value;
      _heightKeys.clear();
      _heightSliderActive = false;
      _heightPreviewPulse?.cancel();
      _heightPreviewPulse = null;
      _error = null;
    });
    if (_tabs.index != value) _tabs.animateTo(value);
  }

  static const _heightAdjustmentKeys = [
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
  ];

  KeyEventResult _heightKeyEvent(KeyEvent event) {
    if (!_heightAdjustmentKeys.contains(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) {
      if (_heightKeys.remove(event.logicalKey)) setState(() {});
    } else if (_selectedTab == _learningTab &&
        _heightSliderFocus.hasFocus &&
        !_busy &&
        !_loadingLearn &&
        !HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isAltPressed &&
        !HardwareKeyboard.instance.isMetaPressed &&
        _heightKeys.add(event.logicalKey)) {
      setState(() {});
    }
    // Let the Material Slider handle the actual value and keyboard step.
    return KeyEventResult.ignored;
  }

  void _clearHeightKeysOnBlur() {
    if (!_heightSliderFocus.hasFocus && _heightKeys.isNotEmpty) {
      setState(_heightKeys.clear);
    }
  }

  void _beginHeightSliderChange(double _) {
    if (_heightKeys.isNotEmpty) return;
    setState(() {
      _heightSliderActive = true;
      _keepShortHeightPreview();
    });
  }

  void _endHeightSliderChange(double _) {
    if (_heightKeys.isNotEmpty || !_heightSliderActive) return;
    setState(() => _heightSliderActive = false);
  }

  // A quick tap can start and finish before Flutter draws a frame. Keep its
  // preview alive long enough for the 300 ms tilt to become visible.
  void _keepShortHeightPreview() {
    _heightPreviewPulse?.cancel();
    if (MediaQuery.disableAnimationsOf(context)) {
      _heightPreviewPulse = null;
      return;
    }
    _heightPreviewPulse = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _heightPreviewPulse = null);
    });
  }

  void _changeBedHeight(double height) {
    setState(() {
      _zone = _zone.withBedHeight(height);
      // Discrete updates (such as accessibility actions) may be delivered
      // without a continuous drag to keep the preview open.
      if (!_heightSliderActive && _heightKeys.isEmpty) {
        _keepShortHeightPreview();
      }
    });
  }

  LayoutPreset _presetFromDraft(String name) {
    final input = _height.text.trim();
    final fromProfile = _profileHeight;
    final centimetres = input.isEmpty
        ? (fromProfile == null ? null : fromProfile * 100)
        : double.tryParse(input);
    if (centimetres == null) {
      throw const FormatException('설치 높이를 먼저 올바르게 입력해 주세요.');
    }
    return LayoutPreset(
      name: name,
      heightCm: centimetres,
      zone: _zone.toGeometry(),
    );
  }

  Future<void> _openLayoutPresets() async {
    final preset = await showDialog<LayoutPreset>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _LayoutPresetsDialog(
        controller: widget.controller,
        draft: _presetFromDraft,
      ),
    );
    if (!mounted || preset == null || _busy || _loadingLearn) return;
    setState(() {
      _height.text = _number(preset.heightCm);
      _zone = BedZone.fromGeometry(preset.geometry);
      _planRevision++;
      _error = null;
    });
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text('‘${preset.name}’을 불러왔습니다. 현재 호실에 아직 적용하지 않았습니다.'),
      ),
    );
  }

  Widget _presetButton() => OutlinedButton.icon(
    onPressed: _busy || _loadingLearn ? null : _openLayoutPresets,
    icon: const Icon(Icons.folder_open_outlined, size: 17),
    label: const Text('프리셋'),
  );

  void _keyboardSave() {
    if (_busy) return;
    if (_selectedTab == _patientTab) {
      _savePatient();
    } else if (_selectedTab == _learningTab && _live) {
      _saveInstallation();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, child) => _buildDialog(context),
  );

  Widget _buildDialog(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Dialog(
      backgroundColor: AppColors.cardBg,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true):
              _keyboardSave,
          const SingleActivator(LogicalKeyboardKey.numpadEnter, control: true):
              _keyboardSave,
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: FocusTraversalGroup(
            policy: WidgetOrderTraversalPolicy(),
            child: SizedBox(
              width: _selectedTab == _learningTab ? 1472 : 956,
              height: _selectedTab == _learningTab ? 900 : 658,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(),
                  Expanded(
                    child: ColoredBox(
                      color: AppColors.pageBg,
                      // Keep drafts and form validation state across tabs.
                      child: IndexedStack(
                        index: _selectedTab,
                        sizing: StackFit.expand,
                        children: [
                          _body(_patientTab, _patientScroll, _patientPanel()),
                          LayoutBuilder(
                            builder: (context, viewport) {
                              final wide = viewport.maxWidth >= 1320;
                              return _body(
                                _learningTab,
                                _learnScroll,
                                _learningPanel(
                                  (viewport.maxHeight - (wide ? 216 : 320))
                                      .clamp(256.0, 620.0),
                                  wide: wide,
                                ),
                                verticalPadding: wide ? 14 : 20,
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  _footer(),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _header() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 19, 16, 13),
        child: Row(
          children: [
            _iconTile(Icons.bed_outlined, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${widget.bed.label} · 호실 설정',
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text('환자 배정, 레이더 설치 및 배경 학습', style: _small),
                ],
              ),
            ),
            IconButton(
              tooltip: '호실 설정 닫기',
              onPressed: _busy ? null : () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: TabBar(
          controller: _tabs,
          onTap: _selectTab,
          labelColor: AppColors.floorBtnSelected,
          unselectedLabelColor: _muted,
          labelStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          unselectedLabelStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
          indicatorColor: AppColors.sidebarActiveBg,
          indicatorSize: TabBarIndicatorSize.tab,
          dividerColor: Colors.transparent,
          tabs: [
            _navTab(Icons.person_outline, '사용자 설정'),
            _navTab(Icons.auto_fix_high, '배경 학습', active: _learningBlocked),
          ],
        ),
      ),
      const Divider(height: 1, color: AppColors.cardBorder),
    ],
  );

  Tab _navTab(IconData icon, String label, {bool active = false}) => Tab(
    height: 42,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17),
        const SizedBox(width: 7),
        Flexible(child: Text(label)),
        if (active) ...[
          const SizedBox(width: 6),
          const Icon(
            Icons.circle,
            size: 7,
            color: AppColors.sidebarActiveBg,
            semanticLabel: '학습 진행 중',
          ),
        ],
      ],
    ),
  );

  Widget _body(
    int index,
    ScrollController scroll,
    Widget child, {
    double verticalPadding = 20,
  }) => TickerMode(
    enabled: _selectedTab == index,
    child: ExcludeFocus(
      excluding: _selectedTab != index,
      child: Scrollbar(
        controller: scroll,
        child: SingleChildScrollView(
          controller: scroll,
          padding: EdgeInsets.symmetric(
            horizontal: 24,
            vertical: verticalPadding,
          ),
          child: child,
        ),
      ),
    ),
  );

  Widget _footer() {
    final patient = _selectedTab == _patientTab;
    final learn = _selectedTab == _learningTab;
    final blocker = learn ? _learnBlocker : null;
    final Widget? left = _learningBlocked
        ? learn
              ? _notice(Icons.lock_outline, '학습이 끝나면 저장하거나 닫을 수 있습니다.')
              : TextButton.icon(
                  onPressed: () => _selectTab(_learningTab),
                  icon: const Icon(Icons.lock_outline, size: 16),
                  label: const Text('배경 학습 진행 중'),
                )
        : patient && !widget.bed.isVacant
        ? _removeAction('환자 배정 해제', Icons.person_remove_outlined, _clearPatient)
        : null;
    final String? hint = learn
        ? (_loadingLearn ? '학습 상태를 불러오는 중…' : blocker)
        : (!_busy && left == null ? 'Ctrl + Enter로 저장' : null);
    final primaryLabel = learn
        ? (_startingLearn
              ? '학습 요청 중…'
              : _learning
              ? '학습 중…'
              : (_learn?.done ?? false)
              ? '다시 학습'
              : '빈방 학습 시작')
        : _saving
        ? '저장 중…'
        : '환자 정보 저장';
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.cardBorder)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 24, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null) ...[
              _notice(Icons.error_outline, _error!, color: _redInk),
              const SizedBox(height: 8),
            ],
            LayoutBuilder(
              builder: (context, constraints) {
                final leading =
                    left ?? (hint == null ? null : Text(hint, style: _small));
                final actions = Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (!learn &&
                        !_busy &&
                        left != null &&
                        constraints.maxWidth >= 650)
                      const Padding(
                        padding: EdgeInsets.only(right: 6),
                        child: Text('Ctrl + Enter', style: _small),
                      ),
                    TextButton(
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      child: const Text('닫기'),
                    ),
                    Tooltip(
                      message: learn
                          ? (blocker ?? '빈방에서 레이더 배경을 학습합니다.')
                          : 'Ctrl + Enter',
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.rowSelectedBg,
                          minimumSize: const Size(0, 42),
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                        ),
                        onPressed:
                            _busy || blocker != null || (learn && _loadingLearn)
                            ? null
                            : learn
                            ? _startLearn
                            : _keyboardSave,
                        icon: Icon(
                          learn ? Icons.play_arrow_rounded : Icons.check,
                          size: 18,
                        ),
                        label: Text(primaryLabel),
                      ),
                    ),
                  ],
                );
                if (constraints.maxWidth < 475) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (leading != null)
                        Align(alignment: Alignment.centerLeft, child: leading),
                      actions,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: leading ?? const SizedBox.shrink(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    actions,
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _removeAction(
    String label,
    IconData icon,
    VoidCallback action, {
    bool enabled = true,
  }) => TextButton.icon(
    onPressed: !enabled || _busy ? null : action,
    style: TextButton.styleFrom(foregroundColor: _redInk),
    icon: Icon(icon, size: 17),
    label: Text(label),
  );

  Widget _iconTile(IconData icon, {double size = 34}) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: _blueTint,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Icon(icon, size: size * .51, color: AppColors.floorBtnSelected),
  );

  Widget _card(
    String title,
    String subtitle,
    IconData icon,
    List<Widget> children,
  ) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.cardBg,
      border: Border.all(color: AppColors.cardBorder),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _iconTile(icon),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(subtitle, style: _small),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ...children,
      ],
    ),
  );

  Widget _notice(
    IconData icon,
    String message, {
    Color color = AppColors.floorBtnSelected,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(icon, size: 16, color: color),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(message, style: _small.copyWith(color: color)),
      ),
    ],
  );

  Widget _columns(
    Widget first,
    Widget second, {
    int firstFlex = 1,
    int secondFlex = 1,
  }) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth < 740
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, const SizedBox(height: 14), second],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: firstFlex, child: first),
              const SizedBox(width: 14),
              Expanded(flex: secondFlex, child: second),
            ],
          ),
  );

  Widget _row(List<Widget> fields, {List<int>? flex, double minWidth = 300}) =>
      LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth < minWidth
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < fields.length; i++) ...[
                    if (i > 0) _gap,
                    fields[i],
                  ],
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < fields.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(flex: flex?[i] ?? 1, child: fields[i]),
                  ],
                ],
              ),
      );

  InputDecoration _input({String? hint, String? suffix}) => InputDecoration(
    hintText: hint,
    hintStyle: _small,
    suffixText: suffix,
    suffixStyle: _small,
    counterText: '',
    isDense: true,
    filled: true,
    fillColor: AppColors.subtleSurface,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(color: AppColors.cardBorder),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(
        color: AppColors.sidebarActiveBg,
        width: 1.5,
      ),
    ),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
    errorMaxLines: 2,
  );

  Widget _labelled(String label, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: _label),
      const SizedBox(height: 5),
      child,
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    String? suffix,
    String? hint,
    int maxLength = 120,
    int lines = 1,
    bool number = false,
    bool signed = false,
    String? Function(String)? validator,
    bool enabled = true,
    ValueChanged<String>? onChanged,
  }) => _labelled(
    label,
    Semantics(
      label: label,
      child: TextFormField(
        controller: controller,
        enabled: enabled && !_busy,
        onChanged: onChanged,
        maxLength: maxLength,
        maxLines: lines,
        textInputAction: lines == 1
            ? TextInputAction.next
            : TextInputAction.newline,
        keyboardType: number
            ? TextInputType.numberWithOptions(decimal: true, signed: signed)
            : null,
        inputFormatters: number
            ? [
                FilteringTextInputFormatter.allow(
                  RegExp(signed ? r'[-0-9.]' : r'[0-9.]'),
                ),
              ]
            : null,
        decoration: _input(hint: hint, suffix: suffix),
        validator: (v) => validator?.call(v?.trim() ?? ''),
      ),
    ),
  );

  static String? Function(String) _range(double low, double high) => (v) {
    if (v.isEmpty) return null;
    final n = double.tryParse(v);
    return n == null || n < low || n > high
        ? '${_number(low)} ~ ${_number(high)} 범위로 입력해 주세요.'
        : null;
  };

  Widget _dropdown(
    String label,
    String selected,
    List<DropdownMenuItem<String>> items,
    ValueChanged<String?> onChanged, {
    bool enabled = true,
    Key? fieldKey,
  }) => _labelled(
    label,
    Semantics(
      label: label,
      child: DropdownButtonFormField<String>(
        key: fieldKey,
        initialValue: selected,
        isDense: true,
        isExpanded: true,
        decoration: _input(),
        items: items,
        onChanged: !enabled || _busy ? null : onChanged,
      ),
    ),
  );

  Widget _segments(
    String label,
    Map<String, String> items,
    String? value,
    ValueChanged<Set<String>> onChanged,
  ) => _labelled(
    label,
    Semantics(
      label: label,
      child: SegmentedButton<String>(
        segments: [
          for (final e in items.entries)
            ButtonSegment(value: e.key, label: Text(e.value), enabled: !_busy),
        ],
        selected: {?value},
        emptySelectionAllowed: true,
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(
          backgroundColor: AppColors.subtleSurface,
          selectedBackgroundColor: _blueTint,
          selectedForegroundColor: AppColors.floorBtnSelected,
          side: const BorderSide(color: AppColors.cardBorder),
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
        onSelectionChanged: _busy ? null : onChanged,
      ),
    ),
  );

  Widget _patientPanel() {
    final bloodItems = [
      ..._bloodTypes,
      if (_blood.isNotEmpty && !_bloodTypes.contains(_blood)) _blood,
    ];
    return Form(
      key: _patientForm,
      child: _columns(
        _card('환자 기본 정보', '* 환자 이름만 필수입니다.', Icons.badge_outlined, [
          _row([
            _field(
              _name,
              '환자 이름 *',
              hint: '예: 홍길동',
              validator: (v) => v.isEmpty || v == '-' ? '환자명을 입력해 주세요.' : null,
            ),
            _field(_patientId, '환자 등록번호', hint: '예: P-10234'),
          ]),
          _gap,
          _row(
            [
              _field(
                _age,
                '나이 (만)',
                suffix: '세',
                maxLength: 3,
                number: true,
                validator: (v) => v.isNotEmpty && (int.tryParse(v) ?? -1) < 0
                    ? '0 이상의 정수'
                    : null,
              ),
              _segments(
                '성별',
                const {'남': '남', '여': '여'},
                _gender.isEmpty ? null : _gender,
                (s) => setState(() => _gender = s.isEmpty ? '' : s.first),
              ),
              _dropdown('혈액형', _blood, [
                const DropdownMenuItem(value: '', child: Text('모름')),
                for (final b in bloodItems)
                  DropdownMenuItem(value: b, child: Text(b)),
              ], (v) => setState(() => _blood = v ?? '')),
            ],
            flex: const [2, 3, 2],
          ),
          if (!widget.bed.isVacant) ...[
            const SizedBox(height: 14),
            _notice(Icons.history, '환자명이나 등록번호를 바꾸면 그 시각부터 측정 기록을 새로 표시합니다.'),
          ],
        ]),
        _card('건강 정보', '필요한 항목만 입력하세요.', Icons.favorite_border, [
          _field(_disease, '주요질환', hint: '예: 고혈압, 당뇨'),
          _gap,
          _field(_notes, '특이사항', hint: '예: 야간 이동 시 도움 필요', lines: 3),
        ]),
        firstFlex: 5,
        secondFlex: 4,
      ),
    );
  }

  String _shortDate(String raw) => raw.replaceFirst('T', ' ').split('.').first;

  Widget _badge(String label, Color ink, Color background) => Container(
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(7),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    child: Text(
      label,
      style: TextStyle(
        color: ink,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        height: 1.25,
      ),
    ),
  );

  Widget _offlinePanel(String message) => _card(
    '실시간 레이더 연결 필요',
    message,
    Icons.sensors_off,
    [_notice(Icons.info_outline, '전체 설정에서 "실시간 레이더 데이터"를 켜 주세요.')],
  );

  Widget _installationPanel({required bool wide}) {
    final free = widget.controller.modules.where(
      (m) => m.label == null && m.serial != _currentSerial,
    );
    final online = _currentModule?.online ?? false;
    final since =
        _currentModule?.installation?.installedAt ?? _installed?.installedAt;
    final enabled = !_busy && !_loadingLearn;
    void markEdited(String _) => setState(() => _installFeedback = null);

    final moduleCard = _card('모듈 연결', '이 침대에 설치할 레이더를 선택하세요.', Icons.link, [
      if (_currentSerial.isNotEmpty) ...[
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _badge(
              online ? '수신 중' : '연결 안 됨',
              online ? _greenInk : _muted,
              online ? AppColors.okSurface : AppColors.pageBg,
            ),
            if (since != null)
              Text('설치 일시  ${_shortDate(since)}', style: _small),
          ],
        ),
        const SizedBox(height: 8),
      ],
      _dropdown(
        '설치할 모듈',
        _module,
        [
          if (_currentSerial.isNotEmpty)
            DropdownMenuItem(
              value: _currentSerial,
              child: Text('$_currentSerial (현재)'),
            ),
          for (final m in free)
            DropdownMenuItem(
              value: m.serial,
              child: Text(
                '${m.serial} · ${m.online ? '수신 중 / 미설치' : '미설치'}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          if (_module != _currentSerial &&
              _module != _manual &&
              _module.isNotEmpty &&
              !free.any((m) => m.serial == _module))
            DropdownMenuItem(value: _module, child: Text('$_module · 목록에 없음')),
          const DropdownMenuItem(value: _manual, child: Text('직접 입력…')),
          const DropdownMenuItem(value: '', child: Text('설치 안 함')),
        ],
        (value) => setState(() {
          _module = value ?? '';
          _installFeedback = null;
        }),
        enabled: enabled,
        fieldKey: ValueKey(_installationRevision),
      ),
      if (_currentSerial.isNotEmpty)
        ModuleWifiSummary(
          key: ValueKey(_currentSerial),
          controller: widget.controller,
          serial: _currentSerial,
          bed: widget.bed.label,
          active: _selectedTab == _learningTab,
          enabled: enabled,
        ),
      if (_module == _manual) ...[
        _gap,
        _field(
          _manualSerial,
          '모듈 시리얼',
          hint: 'HRS-2026-0001',
          maxLength: 13,
          enabled: enabled,
          onChanged: markEdited,
          validator: (value) => HubClient.serialPattern.hasMatch(value)
              ? null
              : 'HRS-2026-0001 형식으로 입력해 주세요.',
        ),
      ],
    ]);
    final ceilingCard = _card(
      '천장 설치',
      '바닥부터 레이더까지의 높이(cm)입니다.',
      Icons.vertical_align_top,
      [
        _field(
          _height,
          '설치 높이',
          suffix: 'cm',
          hint: '예: 250',
          maxLength: 6,
          number: true,
          enabled: enabled,
          onChanged: markEdited,
          validator: _module.isEmpty ? null : _range(0, 1000),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Tooltip(
              message: 'Ctrl + Enter로 설치 저장',
              child: OutlinedButton.icon(
                onPressed: enabled ? _saveInstallation : null,
                icon: const Icon(Icons.check, size: 17),
                label: const Text('설치 저장'),
              ),
            ),
            if (_currentSerial.isNotEmpty)
              _removeAction(
                '모듈 설치 해제',
                Icons.link_off,
                _uninstall,
                enabled: enabled,
              ),
          ],
        ),
        if (_installFeedback case final feedback?) ...[
          const SizedBox(height: 8),
          _notice(Icons.info_outline, feedback),
        ],
      ],
    );
    return Form(
      key: _installForm,
      child: wide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [moduleCard, _gap, ceilingCard],
            )
          : _columns(moduleCard, ceilingCard),
    );
  }

  Widget _learningPanel(double planHeight, {required bool wide}) {
    if (!_live) return _offlinePanel('설치된 레이더가 수신 중일 때 배경을 학습할 수 있습니다.');
    final job = _learn;
    final blocker = _learnBlocker;
    final center = _zone.bounds.center;
    final editable = !_busy && !_loadingLearn;
    final placement = _card(
      '침대 배치',
      '침대를 끌어 놓으세요. 테두리나 모서리를 끌면 크기를 바꿀 수 있습니다.',
      Icons.bed_outlined,
      [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            _planViewChip('침대 맞춤', Icons.center_focus_strong, overview: false),
            _planViewChip('전체 범위', Icons.zoom_out_map, overview: true),
            _presetButton(),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: planHeight,
          child: BedZonePlan(
            key: const ValueKey('bed-zone-plan'),
            zone: _zone,
            overview: _zoneOverview,
            fitRevision: _planRevision,
            showHeight: editable && _previewHeight,
            radarHeight: _radarHeight,
            onChanged: editable
                ? (value) => setState(() => _zone = value)
                : null,
          ),
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            const Icon(
              Icons.sensors,
              color: AppColors.floorBtnSelected,
              size: 16,
            ),
            const SizedBox(width: 6),
            const Expanded(child: Text('천장 레이더 · 격자 1 m', style: _small)),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: editable
                  ? () => setState(() {
                      _zone = _profileZone;
                      _planRevision++;
                    })
                  : null,
              child: const Text('기본값으로'),
            ),
          ],
        ),
      ],
    );
    final detection = _card('감지 구역', '침대 중심은 레이더 바로 아래를 기준으로 표시합니다.', Icons.tune, [
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          _badge(
            '${_metres(_zone.bounds.width)} × ${_metres(_zone.bounds.height)} m',
            AppColors.floorBtnSelected,
            _blueTint,
          ),
          _badge(
            '${_offset(center.dx, '왼쪽', '오른쪽')} · ${_offset(center.dy, '앞', '뒤')}',
            _muted,
            AppColors.pageBg,
          ),
        ],
      ),
      _gap,
      _zoneSlider(
        label: '여유 폭 (점선)',
        value: _zone.margin,
        max: BedZone.maxMargin,
        onChanged: editable
            ? (value) => setState(() => _zone = _zone.withMargin(value))
            : null,
      ),
      const SizedBox(height: 5),
      _zoneSlider(
        label: '침대 높이',
        previewHeight: true,
        value: _zone.bedHeight,
        max: BedZone.maxBedHeight,
        onChanged: editable ? _changeBedHeight : null,
      ),
      const Divider(height: 10, color: AppColors.cardBorder),
      const Text('빈방 학습', style: _label),
      const SizedBox(height: 6),
      if (_startingLearn || job != null)
        _learnStatus(job)
      else
        const Text(
          '시작하면 8초 안에 감지 구역에서 나오세요. 그다음 10초 동안 비어 있는 방을 기록합니다.',
          style: _small,
        ),
      _gap,
      _notice(Icons.info_outline, '이 배치는 빈방 학습이 끝나면 적용됩니다.'),
      if (_learnError != null) ...[
        _gap,
        _notice(Icons.error_outline, _learnError!, color: _redInk),
      ],
      if (blocker != null && !_learningBlocked) ...[
        _gap,
        _notice(Icons.info_outline, blocker),
      ],
    ]);
    final installation = _installationPanel(wide: wide);
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          installation,
          _gap,
          _columns(placement, detection, firstFlex: 7, secondFlex: 4),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 318, child: installation),
        const SizedBox(width: 14),
        Expanded(flex: 7, child: placement),
        const SizedBox(width: 14),
        Expanded(flex: 4, child: detection),
      ],
    );
  }

  Widget _planViewChip(String label, IconData icon, {required bool overview}) =>
      ChoiceChip(
        label: Text(label),
        avatar: Icon(icon, size: 16, color: AppColors.floorBtnSelected),
        showCheckmark: false,
        selectedColor: _blueTint,
        side: BorderSide(
          color: overview == _zoneOverview
              ? AppColors.sidebarActiveBg
              : AppColors.cardBorder,
        ),
        selected: overview == _zoneOverview,
        onSelected: (_) => setState(() {
          _zoneOverview = overview;
          _planRevision++;
        }),
      );

  // Avoid negative zero and unreadable floating-point tails in the readouts.
  static String _metres(double value) =>
      value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  static String _offset(double value, String negative, String positive) {
    if (value.abs() < .005) return '0 m';
    return '${value < 0 ? negative : positive} ${_metres(value.abs())} m';
  }

  Widget _zoneSlider({
    required String label,
    required double value,
    required double max,
    required ValueChanged<double>? onChanged,
    bool previewHeight = false,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: Text(label, style: _label)),
          Text(
            '${_metres(value)} m',
            style: _label.copyWith(color: AppColors.floorBtnSelected),
          ),
        ],
      ),
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 4,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 13),
          showValueIndicator: ShowValueIndicator.never,
        ),

        child: Slider(
          key: previewHeight ? const ValueKey('bed-height-slider') : null,
          focusNode: previewHeight ? _heightSliderFocus : null,
          value: value,
          max: max,
          divisions: (max / BedZone.step).round(),
          onChanged: onChanged,
          onChangeStart: previewHeight && onChanged != null
              ? _beginHeightSliderChange
              : null,
          onChangeEnd: previewHeight && onChanged != null
              ? _endHeightSliderChange
              : null,
          semanticFormatterCallback: (value) => '$label ${_metres(value)} 미터',
        ),
      ),
    ],
  );

  Widget _learnStatus(LearnStatus? job) {
    final state = _startingLearn ? 'request' : job?.state;
    final (title, label, tone, background, icon) = switch (state) {
      'preparing' => (
        '감지 구역에서 나가세요',
        '1 / 3  준비',
        _amberInk,
        AppColors.watchSurface,
        Icons.directions_walk,
      ),
      'capturing' => (
        '빈방을 기록하고 있어요',
        '2 / 3  기록',
        AppColors.floorBtnSelected,
        _blueTint,
        Icons.radar,
      ),
      'learning' => (
        '배경 프로필 계산 중',
        '3 / 3  학습',
        AppColors.floorBtnSelected,
        _blueTint,
        Icons.auto_fix_high,
      ),
      'applying' => (
        '새 배경 프로필 적용 중',
        '3 / 3  적용',
        AppColors.floorBtnSelected,
        _blueTint,
        Icons.sync,
      ),
      'done' => (
        '배경 학습 완료',
        '새 프로필 적용됨',
        _greenInk,
        AppColors.okSurface,
        Icons.check_circle_outline,
      ),
      'failed' => (
        '배경 학습 실패',
        '다시 시도 가능',
        _redInk,
        AppColors.riskSurface,
        Icons.error_outline,
      ),
      _ => (
        '학습을 요청하고 있어요',
        '허브 응답 대기',
        AppColors.floorBtnSelected,
        _blueTint,
        Icons.hourglass_top,
      ),
    };
    // The countdown follows received radar frames, not a local wall clock.
    final countdown = switch (state) {
      'preparing' =>
        RegExp(r'(\d+)\s*초').firstMatch(job!.message)?.group(1) ??
            (job.progress == 0 ? '8' : null),
      'capturing' => RegExp(r'(\d+)\s*초').firstMatch(job!.message)?.group(1),
      _ => null,
    };
    final String? detail = switch (state) {
      'preparing' => '침대 주변에 아무도 남지 않도록 해 주세요.',
      'capturing' => '아직 들어가지 말고 움직임을 피해 주세요.',
      'request' => '모듈에 학습 시작을 요청했습니다.',
      _ => job?.error ?? job?.message,
    };
    final previous = job?.previousFloorBaselineDb;
    final baseline = job?.floorBaselineDb;
    final showProgress = _startingLearn || (job?.running ?? false);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Row(
              children: [
                Icon(icon, size: 20, color: tone),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: _small.copyWith(
                          color: tone,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        title,
                        style: TextStyle(
                          color: tone,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                if (countdown != null)
                  Text(
                    '$countdown 초',
                    style: TextStyle(
                      color: tone,
                      fontSize: 29,
                      fontWeight: FontWeight.w800,
                      height: 1,
                    ),
                  ),
              ],
            ),
          ),
          if (detail != null && detail.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(detail, style: _small.copyWith(color: tone)),
          ],
          if (showProgress) ...[
            _gap,
            LinearProgressIndicator(
              value: state == 'preparing' || state == 'capturing'
                  ? job?.progress
                  : null,
              color: tone,
              backgroundColor: tone.withValues(alpha: .14),
              minHeight: 6,
              borderRadius: BorderRadius.circular(4),
              semanticsLabel: '배경 학습 진행률',
            ),
          ],
          if (state == 'done' && baseline != null) ...[
            _gap,
            Text(
              '바닥 기준값  ${previous == null ? '' : '${previous.toStringAsFixed(2)} → '}'
              '${baseline.toStringAsFixed(2)} dB',
              style: _label.copyWith(color: tone),
            ),
          ],
          if (!showProgress && job?.started != null) ...[
            const SizedBox(height: 4),
            Text('시작 일시  ${_shortDate(job!.started!)}', style: _small),
          ],
        ],
      ),
    );
  }
}
