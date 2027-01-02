import 'package:flutter/material.dart';

/// Desktop look (kme_pos PALETTE_2026): slate background, white cards, dark
/// navy header with light text, blue accent.
class KmeColors {
  static const bgApp = Color(0xFFF1F5F9);
  static const card = Color(0xFFFFFFFF);
  static const border = Color(0xFFCBD5E1);
  static const text = Color(0xFF0F172A);
  static const muted = Color(0xFF475569);
  static const accent = Color(0xFF2563EB);
  static const success = Color(0xFF059669);
  static const danger = Color(0xFFDC2626);
  static const header = Color(0xFF0F172A);
  static const headerFg = Color(0xFFE2E8F0);
  static const menuBar = Color(0xFF1E293B);
  static const menuSel = Color(0xFF334155);
}

ThemeData kmeTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: KmeColors.accent,
    primary: KmeColors.accent,
    error: KmeColors.danger,
    surface: KmeColors.bgApp,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: KmeColors.bgApp,
    appBarTheme: const AppBarTheme(
      backgroundColor: KmeColors.header,
      foregroundColor: KmeColors.headerFg,
      iconTheme: IconThemeData(color: KmeColors.headerFg),
      actionsIconTheme: IconThemeData(color: KmeColors.headerFg),
      titleTextStyle: TextStyle(color: KmeColors.headerFg, fontSize: 18, fontWeight: FontWeight.w700),
      toolbarHeight: 56,
    ),
    cardTheme: CardThemeData(
      color: KmeColors.card,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: KmeColors.border),
      ),
    ),
    dialogTheme: DialogThemeData(backgroundColor: KmeColors.card),
    tabBarTheme: const TabBarThemeData(
      labelColor: KmeColors.accent,
      unselectedLabelColor: KmeColors.muted,
      indicatorColor: KmeColors.accent,
    ),
  );
}
