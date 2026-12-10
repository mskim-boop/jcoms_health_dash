import 'package:flutter/material.dart';

/// A안 · 익숙한 관제 — shared semantic colors.
class AppColors {
  static const sidebarBg = Color(0xFF142B73);
  static const sidebarActiveBg = Color(0xFF334FB5);
  static const sidebarText = Color(0xFFE6EEFF);
  static const sidebarTextActive = Colors.white;

  static const pageBg = Color(0xFFEFF3F9);
  static const cardBg = Colors.white;
  static const subtleSurface = Color(0xFFF5F7FB);
  static const tintSurface = Color(0xFFE8EEFF);
  static const cardBorder = Color(0xFFCFD9E8);
  static const strongBorder = Color(0xFF9BADCC);
  static const modalVeil = Color(0xFF142243);

  static const floorBtnDefault = tintSurface;
  static const floorBtnSelected = Color(0xFF294CBC);
  static const brandInk = Color(0xFF23459E);
  static const rowSelectedBg = floorBtnSelected;
  static const rowHoverBg = subtleSurface;

  static const statusRed = Color(0xFFA51C2B);
  static const riskSurface = Color(0xFFFDECEF);
  static const riskBorder = Color(0xFFD34E5D);
  static const statusOrange = Color(0xFF8E4100);
  static const watchSurface = Color(0xFFFFF2E1);
  static const watchBorder = Color(0xFFD68C36);
  static const statusGreen = Color(0xFF15583D);
  static const okSurface = Color(0xFFEAF6EE);
  static const okBorder = Color(0xFF83BBA0);

  static const statusGray = Color(0xFF3D5470);
  static const awaySurface = Color(0xFFEBF0F7);
  static const awayBorder = Color(0xFFA4B3C7);
  static const waitInk = Color(0xFF3F4D81);
  static const waitSurface = Color(0xFFEBEEFA);
  static const waitBorder = Color(0xFF9EA9D6);
  static const statusVacant = Color(0xFF485463);
  static const emptySurface = Color(0xFFF0F3F7);
  static const emptyBorder = Color(0xFFA9B4C2);
  static const offlineInk = Color(0xFF653969);
  static const offlineSurface = Color(0xFFF3EAF5);
  static const offlineBorder = Color(0xFFB596BB);

  static const textPrimary = Color(0xFF15243C);
  static const textSecondary = Color(0xFF4C5C74);
  static const textQuiet = Color(0xFF546680);
}

class AppSpace {
  static const x4 = 4.0;
  static const x8 = 8.0;
  static const x12 = 12.0;
  static const x16 = 16.0;
  static const x20 = 20.0;
  static const x24 = 24.0;
  static const x32 = 32.0;
  static const r8 = Radius.circular(8);
  static const r12 = Radius.circular(12);
  static const r16 = Radius.circular(16);
  static const controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(r8),
  );
  static const panelShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(r16),
  );
}

class AppType {
  static const family = 'NotoSansKR';
  static const tabular = [FontFeature.tabularFigures()];
  static const caption = TextStyle(
    fontFamily: family,
    fontSize: 13,
    height: 18 / 13,
    fontWeight: FontWeight.w700,
  );
  static const meta = TextStyle(
    fontFamily: family,
    fontSize: 15,
    height: 23 / 15,
    fontWeight: FontWeight.w500,
  );
  static const button = TextStyle(
    fontFamily: family,
    fontSize: 16,
    height: 22 / 16,
    fontWeight: FontWeight.w700,
  );
  static const body = TextStyle(
    fontFamily: family,
    fontSize: 18,
    height: 28 / 18,
  );
  static const strong = TextStyle(
    fontFamily: family,
    fontSize: 18,
    height: 26 / 18,
    fontWeight: FontWeight.w700,
  );
  static const loud = TextStyle(
    fontFamily: family,
    fontSize: 20,
    height: 28 / 20,
    fontWeight: FontWeight.w700,
  );
  static const section = TextStyle(
    fontFamily: family,
    fontSize: 25,
    height: 35 / 25,
    fontWeight: FontWeight.w700,
  );
  static const title = TextStyle(
    fontFamily: family,
    fontSize: 36,
    height: 48 / 36,
    fontWeight: FontWeight.w700,
  );
  static const metric = TextStyle(
    fontFamily: family,
    fontSize: 38,
    height: 43 / 38,
    fontWeight: FontWeight.w800,
    fontFeatures: tabular,
  );
}

ThemeData buildAppTheme() {
  const shape = WidgetStatePropertyAll<OutlinedBorder>(AppSpace.controlShape);
  const buttonText = WidgetStatePropertyAll<TextStyle>(AppType.button);
  const buttonSize = WidgetStatePropertyAll<Size>(Size(0, 44));
  const buttonPadding = WidgetStatePropertyAll<EdgeInsetsGeometry>(
    EdgeInsets.symmetric(horizontal: AppSpace.x16),
  );
  final palette =
      ColorScheme.fromSeed(
        seedColor: AppColors.floorBtnSelected,
        brightness: Brightness.light,
      ).copyWith(
        primary: AppColors.floorBtnSelected,
        primaryContainer: AppColors.tintSurface,
        onPrimaryContainer: AppColors.brandInk,
        secondary: AppColors.brandInk,
        secondaryContainer: AppColors.tintSurface,
        onSecondaryContainer: AppColors.brandInk,
        surface: AppColors.cardBg,
        surfaceContainerLow: AppColors.subtleSurface,
        surfaceContainerHighest: AppColors.emptySurface,
        onSurface: AppColors.textPrimary,
        onSurfaceVariant: AppColors.textSecondary,
        outline: AppColors.strongBorder,
        outlineVariant: AppColors.cardBorder,
        error: AppColors.statusRed,
        errorContainer: AppColors.riskSurface,
        onErrorContainer: AppColors.statusRed,
      );
  return ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: AppColors.pageBg,
    colorScheme: palette,
    fontFamily: AppType.family,
    textTheme: const TextTheme(
      bodyMedium: TextStyle(color: AppColors.textPrimary),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: AppColors.cardBg,
      shape: AppSpace.panelShape,
    ),
    filledButtonTheme: const FilledButtonThemeData(
      style: ButtonStyle(
        shape: shape,
        minimumSize: buttonSize,
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        shape: shape,
        minimumSize: buttonSize,
        padding: buttonPadding,
        textStyle: buttonText,
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.disabled)
                ? AppColors.cardBorder
                : AppColors.strongBorder,
          ),
        ),
      ),
    ),
    textButtonTheme: const TextButtonThemeData(
      style: ButtonStyle(
        shape: shape,
        minimumSize: buttonSize,
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    iconButtonTheme: const IconButtonThemeData(
      style: ButtonStyle(shape: shape),
    ),
  );
}
