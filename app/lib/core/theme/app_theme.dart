import 'package:flutter/material.dart';

class AppTheme {
  static const Color accentCyan = Color(0xFF38BDF8);
  static const Color okEmerald = Color(0xFF10B981);
  static const Color warnAmber = Color(0xFFF59E0B);
  static const Color critRose = Color(0xFFEF4444);

  static ThemeData dark() {
    const bgCanvas = Color(0xFF0B0F17);
    const bgSurface = Color(0xFF111827);
    const bgElevated = Color(0xFF172033);
    const borderSubtle = Color(0xFF1F2937);

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bgCanvas,
      colorScheme: const ColorScheme.dark(
        primary: accentCyan,
        secondary: okEmerald,
        surface: bgSurface,
        error: critRose,
        onPrimary: Color(0xFF082F49),
        onSurface: Color(0xFFF1F5F9),
      ),
      cardTheme: CardThemeData(
        color: bgSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: borderSubtle),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: bgSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bgElevated,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: borderSubtle),
        ),
      ),
      dividerColor: borderSubtle,
    );
  }

  static ThemeData light() {
    const bgCanvas = Color(0xFFF4F6FA);
    const bgSurface = Color(0xFFFFFFFF);
    const borderSubtle = Color(0xFFE2E8F0);

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: bgCanvas,
      colorScheme: const ColorScheme.light(
        primary: Color(0xFF0284C7),
        secondary: Color(0xFF059669),
        surface: bgSurface,
        error: Color(0xFFDC2626),
      ),
      cardTheme: CardThemeData(
        color: bgSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: borderSubtle),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: bgSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      dividerColor: borderSubtle,
    );
  }
}
