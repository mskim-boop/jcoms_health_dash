import 'dart:async';

// Keep the same Material components as the dashboard.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'state/dashboard_controller.dart';
import 'theme/app_theme.dart';
import 'widgets/dashboard_page.dart';
import 'widgets/dashboard_toolbar.dart';

void main() => runApp(const RhcMonitorApp());

class RhcMonitorApp extends StatelessWidget {
  const RhcMonitorApp({
    super.key,
    this.createController = DashboardController.new,
  });

  final DashboardController Function() createController;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => createController()..init(),
      child: MaterialApp(
        title: 'JcomsCare',
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: const _DashboardHome(),
      ),
    );
  }
}

class _DashboardHome extends StatefulWidget {
  const _DashboardHome();

  @override
  State<_DashboardHome> createState() => _DashboardHomeState();
}

class _DashboardHomeState extends State<_DashboardHome> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_handleFullscreenKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleFullscreenKey);
    super.dispose();
  }

  KeyEventResult _handleFullscreenKey(KeyEvent event) {
    final controller = context.read<DashboardController>();
    if (controller.loading) return KeyEventResult.ignored;
    final escape = event.logicalKey == LogicalKeyboardKey.escape;
    if (escape && event is KeyDownEvent) {
      // Dismiss a dashboard selector before leaving full screen, even on hover.
      final route = ModalRoute.of(context);
      if (route != null && route.isCurrent && route.willHandlePopInternally) {
        Navigator.of(context).pop();
        return KeyEventResult.handled;
      }
    }
    final exit = escape && controller.settings.fullscreen;
    if (event.logicalKey != LogicalKeyboardKey.f11 && !exit) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      unawaited(changeDashboardFullscreen(context, exit: exit));
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final (loading, error) = context.select(
      (DashboardController controller) =>
          (controller.loading, controller.loadError),
    );
    return Scaffold(
      backgroundColor: AppColors.pageBg,
      body: switch ((loading, error)) {
        (true, _) => const Center(child: CircularProgressIndicator()),
        (false, final String message) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              '데이터를 불러오지 못했습니다.\n$message',
              textAlign: TextAlign.center,
            ),
          ),
        ),
        _ => const DashboardPage(),
      },
    );
  }
}
