import 'package:flutter/material.dart';

@immutable
class OpsColors extends ThemeExtension<OpsColors> {
  final Color bgCanvas;
  final Color bgSurface;
  final Color bgElevated;
  final Color bgSubtle;
  final Color borderSubtle;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color brand;
  final Color accent;
  final Color accentSoft;
  final Color ok;
  final Color okSoft;
  final Color warn;
  final Color warnSoft;
  final Color crit;
  final Color critSoft;
  final Color terminalBg;

  const OpsColors({
    required this.bgCanvas,
    required this.bgSurface,
    required this.bgElevated,
    required this.bgSubtle,
    required this.borderSubtle,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.brand,
    required this.accent,
    required this.accentSoft,
    required this.ok,
    required this.okSoft,
    required this.warn,
    required this.warnSoft,
    required this.crit,
    required this.critSoft,
    required this.terminalBg,
  });

  static const dark = OpsColors(
    bgCanvas: Color(0xFF08131E),
    bgSurface: Color(0xFF0D1C2B),
    bgElevated: Color(0xFF13263A),
    bgSubtle: Color(0xFF1A324B),
    borderSubtle: Color(0xFF1F364E),
    borderStrong: Color(0xFF314E6E),
    textPrimary: Color(0xFFF5F7F9),
    textSecondary: Color(0xFFC6D2DF),
    textMuted: Color(0xFF889BB0),
    brand: Color(0xFFF2A33C),
    accent: Color(0xFF38BDF8),
    accentSoft: Color(0x2438BDF8),
    ok: Color(0xFF10B981),
    okSoft: Color(0x2410B981),
    warn: Color(0xFFF59E0B),
    warnSoft: Color(0x24F59E0B),
    crit: Color(0xFFF43F5E),
    critSoft: Color(0x26F43F5E),
    terminalBg: Color(0xFF060F18),
  );

  static const light = OpsColors(
    bgCanvas: Color(0xFFF5F7F9),
    bgSurface: Color(0xFFFFFFFF),
    bgElevated: Color(0xFFF8FAFC),
    bgSubtle: Color(0xFFEBF0F5),
    borderSubtle: Color(0xFFDCE4EC),
    borderStrong: Color(0xFFB7C6D6),
    textPrimary: Color(0xFF0A1B2A),
    textSecondary: Color(0xFF33475B),
    textMuted: Color(0xFF566B80),
    brand: Color(0xFFD98218),
    accent: Color(0xFF0284C7),
    accentSoft: Color(0x1A0284C7),
    ok: Color(0xFF059669),
    okSoft: Color(0x1A059669),
    warn: Color(0xFFD97706),
    warnSoft: Color(0x1CD97706),
    crit: Color(0xFFDC2626),
    critSoft: Color(0x1ADC2626),
    terminalBg: Color(0xFF0A1B2A),
  );

  static OpsColors of(BuildContext context) {
    final ext = Theme.of(context).extension<OpsColors>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  @override
  OpsColors copyWith({
    Color? bgCanvas,
    Color? bgSurface,
    Color? bgElevated,
    Color? bgSubtle,
    Color? borderSubtle,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? brand,
    Color? accent,
    Color? accentSoft,
    Color? ok,
    Color? okSoft,
    Color? warn,
    Color? warnSoft,
    Color? crit,
    Color? critSoft,
    Color? terminalBg,
  }) {
    return OpsColors(
      bgCanvas: bgCanvas ?? this.bgCanvas,
      bgSurface: bgSurface ?? this.bgSurface,
      bgElevated: bgElevated ?? this.bgElevated,
      bgSubtle: bgSubtle ?? this.bgSubtle,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      brand: brand ?? this.brand,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      ok: ok ?? this.ok,
      okSoft: okSoft ?? this.okSoft,
      warn: warn ?? this.warn,
      warnSoft: warnSoft ?? this.warnSoft,
      crit: crit ?? this.crit,
      critSoft: critSoft ?? this.critSoft,
      terminalBg: terminalBg ?? this.terminalBg,
    );
  }

  @override
  OpsColors lerp(ThemeExtension<OpsColors>? other, double t) {
    if (other is! OpsColors) return this;
    return OpsColors(
      bgCanvas: Color.lerp(bgCanvas, other.bgCanvas, t)!,
      bgSurface: Color.lerp(bgSurface, other.bgSurface, t)!,
      bgElevated: Color.lerp(bgElevated, other.bgElevated, t)!,
      bgSubtle: Color.lerp(bgSubtle, other.bgSubtle, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      brand: Color.lerp(brand, other.brand, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      ok: Color.lerp(ok, other.ok, t)!,
      okSoft: Color.lerp(okSoft, other.okSoft, t)!,
      warn: Color.lerp(warn, other.warn, t)!,
      warnSoft: Color.lerp(warnSoft, other.warnSoft, t)!,
      crit: Color.lerp(crit, other.crit, t)!,
      critSoft: Color.lerp(critSoft, other.critSoft, t)!,
      terminalBg: Color.lerp(terminalBg, other.terminalBg, t)!,
    );
  }
}

class AppTheme {
  static const Color accentCyan = Color(0xFF38BDF8);
  static const Color brandAmber = Color(0xFFF2A33C);
  static const Color okEmerald = Color(0xFF10B981);
  static const Color warnAmber = Color(0xFFF59E0B);
  static const Color critRose = Color(0xFFF43F5E);

  static ThemeData dark() => _build(Brightness.dark, OpsColors.dark);

  static ThemeData light() => _build(Brightness.light, OpsColors.light);

  static ThemeData _build(Brightness brightness, OpsColors c) {
    final isDark = brightness == Brightness.dark;
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: isDark ? const Color(0xFF062033) : Colors.white,
      secondary: c.ok,
      onSecondary: isDark ? const Color(0xFF052E1E) : Colors.white,
      error: c.crit,
      onError: Colors.white,
      surface: c.bgSurface,
      onSurface: c.textPrimary,
      surfaceContainerHighest: c.bgElevated,
      outline: c.borderSubtle,
      outlineVariant: c.borderStrong,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: c.bgCanvas,
      colorScheme: colorScheme,
      dividerColor: c.borderSubtle,
      extensions: [c],
      textTheme: TextTheme(
        titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: c.textPrimary),
        titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.textPrimary),
        titleSmall: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.textPrimary),
        bodyLarge: TextStyle(fontSize: 15, height: 1.5, color: c.textPrimary),
        bodyMedium: TextStyle(fontSize: 14, height: 1.45, color: c.textPrimary),
        bodySmall: TextStyle(fontSize: 13, height: 1.4, color: c.textSecondary),
        labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: c.textPrimary),
        labelSmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.textMuted),
      ),
      cardTheme: CardThemeData(
        color: c.bgSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: c.borderSubtle),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: c.bgSurface,
        foregroundColor: c.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: Border(bottom: BorderSide(color: c.borderSubtle)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.bgSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: c.borderSubtle),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.bgSurface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.bgElevated,
        labelStyle: TextStyle(fontSize: 14, color: c.textSecondary),
        hintStyle: TextStyle(fontSize: 14, color: c.textMuted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: c.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: c.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: c.accent, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 42),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 42),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          side: BorderSide(color: c.borderStrong),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: c.bgSurface,
        indicatorColor: c.accentSoft,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(color: selected ? c.accent : c.textMuted, size: 22);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? c.accent : c.textSecondary,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: c.bgSurface,
        indicatorColor: c.accentSoft,
        selectedIconTheme: IconThemeData(color: c.accent),
        unselectedIconTheme: IconThemeData(color: c.textMuted),
        selectedLabelTextStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.accent),
        unselectedLabelTextStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.textSecondary),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.bgElevated,
        selectedColor: c.accentSoft,
        side: BorderSide(color: c.borderSubtle),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        labelStyle: TextStyle(fontSize: 13, color: c.textPrimary),
      ),
      tabBarTheme: TabBarThemeData(
        indicatorColor: c.accent,
        labelColor: c.accent,
        unselectedLabelColor: c.textSecondary,
        dividerColor: c.borderSubtle,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return c.textMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.ok;
          return c.bgSubtle;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.ok;
          return c.borderStrong;
        }),
      ),
    );
  }
}
