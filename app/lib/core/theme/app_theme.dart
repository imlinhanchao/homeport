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
  final Color brandSoft;
  final Color accent;
  final Color accentSoft;
  final Color info;
  final Color infoSoft;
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
    required this.brandSoft,
    required this.accent,
    required this.accentSoft,
    required this.info,
    required this.infoSoft,
    required this.ok,
    required this.okSoft,
    required this.warn,
    required this.warnSoft,
    required this.crit,
    required this.critSoft,
    required this.terminalBg,
  });

  static const dark = OpsColors(
    bgCanvas: Color(0xFF0A0D12),
    bgSurface: Color(0xFF131820),
    bgElevated: Color(0xFF1A212C),
    bgSubtle: Color(0xFF222B38),
    borderSubtle: Color(0xFF232C3A),
    borderStrong: Color(0xFF334054),
    textPrimary: Color(0xFFF3F5F8),
    textSecondary: Color(0xFFA7B3C4),
    textMuted: Color(0xFF6E7C91),
    brand: Color(0xFFF2A33C),
    brandSoft: Color(0x24F2A33C),
    accent: Color(0xFFF2A33C),
    accentSoft: Color(0x24F2A33C),
    info: Color(0xFF38BDF8),
    infoSoft: Color(0x2438BDF8),
    ok: Color(0xFF22C55E),
    okSoft: Color(0x1F22C55E),
    warn: Color(0xFFF59E0B),
    warnSoft: Color(0x24F59E0B),
    crit: Color(0xFFEF4444),
    critSoft: Color(0x24EF4444),
    terminalBg: Color(0xFF07090D),
  );

  static const light = OpsColors(
    bgCanvas: Color(0xFFF4F5F7),
    bgSurface: Color(0xFFFFFFFF),
    bgElevated: Color(0xFFECEFF3),
    bgSubtle: Color(0xFFE5E9F0),
    borderSubtle: Color(0xFFE3E7EE),
    borderStrong: Color(0xFFCBD2DD),
    textPrimary: Color(0xFF0F141B),
    textSecondary: Color(0xFF475569),
    textMuted: Color(0xFF7B8798),
    brand: Color(0xFFD98218),
    brandSoft: Color(0x1AD98218),
    accent: Color(0xFFD98218),
    accentSoft: Color(0x1AD98218),
    info: Color(0xFF0284C7),
    infoSoft: Color(0x180284C7),
    ok: Color(0xFF16A34A),
    okSoft: Color(0x1816A34A),
    warn: Color(0xFFD97706),
    warnSoft: Color(0x1CD97706),
    crit: Color(0xFFDC2626),
    critSoft: Color(0x1ADC2626),
    terminalBg: Color(0xFF0A0D12),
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
    Color? brandSoft,
    Color? accent,
    Color? accentSoft,
    Color? info,
    Color? infoSoft,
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
      brandSoft: brandSoft ?? this.brandSoft,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      info: info ?? this.info,
      infoSoft: infoSoft ?? this.infoSoft,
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
      brandSoft: Color.lerp(brandSoft, other.brandSoft, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      info: Color.lerp(info, other.info, t)!,
      infoSoft: Color.lerp(infoSoft, other.infoSoft, t)!,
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
  static const Color okEmerald = Color(0xFF22C55E);
  static const Color warnAmber = Color(0xFFF59E0B);
  static const Color critRose = Color(0xFFEF4444);

  static ThemeData dark() => _build(Brightness.dark, OpsColors.dark);

  static ThemeData light() => _build(Brightness.light, OpsColors.light);

  static ThemeData _build(Brightness brightness, OpsColors c) {
    final isDark = brightness == Brightness.dark;
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: c.brand,
      onPrimary: isDark ? const Color(0xFF1A1002) : Colors.white,
      secondary: c.info,
      onSecondary: isDark ? const Color(0xFF041C2B) : Colors.white,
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
        headlineSmall: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.4, color: c.textPrimary),
        titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.2, color: c.textPrimary),
        titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.textPrimary),
        titleSmall: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.textPrimary),
        bodyLarge: TextStyle(fontSize: 15, height: 1.5, color: c.textPrimary),
        bodyMedium: TextStyle(fontSize: 14, height: 1.45, color: c.textPrimary),
        bodySmall: TextStyle(fontSize: 13, height: 1.4, color: c.textSecondary),
        labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.textPrimary),
        labelSmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.textMuted),
      ),
      cardTheme: CardThemeData(
        color: c.bgSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide.none,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: c.bgCanvas,
        foregroundColor: c.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.textPrimary),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.bgSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide.none,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.bgSurface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: c.borderStrong,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? c.bgElevated : c.textPrimary,
        contentTextStyle: TextStyle(color: isDark ? c.textPrimary : Colors.white, fontSize: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.bgElevated,
        labelStyle: TextStyle(fontSize: 14, color: c.textSecondary),
        hintStyle: TextStyle(fontSize: 14, color: c.textMuted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: c.brand, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          side: BorderSide(color: c.borderStrong),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.brand,
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        backgroundColor: c.bgSurface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: c.brandSoft,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(color: selected ? c.brand : c.textMuted, size: 22);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? c.brand : c.textMuted,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: c.bgSurface,
        indicatorColor: c.brandSoft,
        selectedIconTheme: IconThemeData(color: c.brand),
        unselectedIconTheme: IconThemeData(color: c.textMuted),
        selectedLabelTextStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.brand),
        unselectedLabelTextStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.textSecondary),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.bgElevated,
        selectedColor: c.brandSoft,
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        labelStyle: TextStyle(fontSize: 13, color: c.textPrimary),
      ),
      tabBarTheme: TabBarThemeData(
        indicatorColor: c.brand,
        labelColor: c.brand,
        unselectedLabelColor: c.textSecondary,
        dividerColor: Colors.transparent,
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
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }
}
