import 'package:flutter/material.dart';

/// 디자인 시안(monitoring page.png)에서 추출한 색상 팔레트.
class AppColors {
  static const sidebarBg = Color(0xFF29249B);
  static const sidebarActiveBg = Color(0xFF4865E0);
  static const sidebarText = Color(0xFFC7CBEE);
  static const sidebarTextActive = Colors.white;

  static const pageBg = Color(0xFFEFF3F9);
  static const cardBg = Colors.white;
  static const cardBorder = Color(0xFFE3E8F1);

  static const floorBtnDefault = Color(0xFF4AC3FF); // 기본 배경색
  static const floorBtnSelected = Color(0xFF003A92); // 선택된 버튼 배경색

  static const rowSelectedBg = Color(0xFF3355D6);
  static const rowHoverBg = Color(0xFFE7EAF2);

  static const statusGreen = Color(0xFF34C759);
  static const statusOrange = Color(0xFFFF9F0A);
  static const statusRed = Color(0xFFFF3B30);
  static const statusGray = Color(0xFF9AA0A9);
  static const statusVacant = Color(0xFF2B2F3A);

  static const textPrimary = Color(0xFF1C2233);
  static const textSecondary = Color(0xFF8A90A2);
}

ThemeData buildAppTheme() {
  return ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: AppColors.pageBg,
    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.floorBtnSelected,
      brightness: Brightness.light,
    ),
    fontFamily: 'NotoSansKR',
    textTheme: const TextTheme(
      bodyMedium: TextStyle(color: AppColors.textPrimary),
    ),
  );
}
