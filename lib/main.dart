import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'state/dashboard_controller.dart';
import 'theme/app_theme.dart';
import 'widgets/dashboard_page.dart';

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

class _DashboardHome extends StatelessWidget {
  const _DashboardHome();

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
