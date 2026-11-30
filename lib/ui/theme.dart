import 'package:flutter/material.dart';

import '../game/models.dart';

/// Centralized palette so the board, panels, and chips stay consistent.
class AppColors {
  static const red = Color(0xFFD64545);
  static const redDark = Color(0xFF7A2222);
  static const blue = Color(0xFF3A6EA5);
  static const blueDark = Color(0xFF1E3C5A);
  static const bystander = Color(0xFFD8C3A0);
  static const bystanderText = Color(0xFF5A4A2E);
  static const assassin = Color(0xFF1A1A1A);
  static const hiddenCard = Color(0xFFEDE3CF);
  static const hiddenCardText = Color(0xFF2B2B2B);
  static const background = Color(0xFF14161A);
  static const panel = Color(0xFF1E2229);

  static Color forTeam(Team team) => team == Team.red ? red : blue;

  static Color forKind(CardKind kind) {
    switch (kind) {
      case CardKind.redAgent:
        return red;
      case CardKind.blueAgent:
        return blue;
      case CardKind.bystander:
        return bystander;
      case CardKind.assassin:
        return assassin;
    }
  }

  static Color textForKind(CardKind kind) {
    switch (kind) {
      case CardKind.bystander:
        return bystanderText;
      case CardKind.redAgent:
      case CardKind.blueAgent:
      case CardKind.assassin:
        return Colors.white;
    }
  }
}

ThemeData buildTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.background,
    colorScheme: base.colorScheme.copyWith(
      primary: AppColors.blue,
      secondary: AppColors.red,
      surface: AppColors.panel,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.panel,
      elevation: 0,
    ),
    cardTheme: const CardThemeData(color: AppColors.panel),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
  );
}
