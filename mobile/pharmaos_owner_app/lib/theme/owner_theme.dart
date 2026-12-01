// ثيم تطبيق المدير البسيط والفاتح والاحترافي - PharmaOS Owner Light Theme
import 'package:flutter/material.dart';

class OwnerTheme {
  // ألوان فاتحة بسيطة ومريحة للعين
  static const Color primaryTeal = Color(0xFF0F766E);
  static const Color primaryTealLight = Color(0xFF0D9488);
  static const Color primaryTealSoft = Color(0xFFCCFBF1);
  static const Color accentAmber = Color(0xFFD97706);
  static const Color accentBlue = Color(0xFF2563EB);
  static const Color dangerRed = Color(0xFFDC2626);
  static const Color successGreen = Color(0xFF16A34A);

  static const Color lightBg = Color(0xFFF8FAFC);
  static const Color cardBg = Color(0xFFFFFFFF);
  static const Color subtleBg = Color(0xFFF1F5F9);
  static const Color borderColor = Color(0xFFE2E8F0);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSecondary = Color(0xFF475569);
  static const Color textMuted = Color(0xFF64748B);

  // ثوابت توافق اختيارية محولة إلى ألوان فاتحة نظيفة
  static const Color primaryEmerald = primaryTeal;
  static const Color primaryEmeraldLight = primaryTealLight;
  static const Color accentGold = accentAmber;
  static const Color accentGoldLight = Color(0xFFF59E0B);
  static const Color darkBg = lightBg;
  static const Color darkCard = cardBg;
  static const Color darkCardElevated = subtleBg;
  static const Color surfaceBorder = borderColor;

  static ThemeData get themeData {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: lightBg,
      primaryColor: primaryTeal,
      colorScheme: const ColorScheme.light(
        primary: primaryTeal,
        secondary: accentBlue,
        surface: cardBg,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: textPrimary,
        error: dangerRed,
      ),
      fontFamily: 'Cairo',
      appBarTheme: const AppBarTheme(
        backgroundColor: cardBg,
        foregroundColor: textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          fontFamily: 'Cairo',
        ),
        iconTheme: IconThemeData(color: textPrimary),
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: borderColor, width: 1),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: borderColor,
        thickness: 1,
      ),
      dataTableTheme: const DataTableThemeData(
        headingRowColor: WidgetStatePropertyAll(subtleBg),
        headingTextStyle: TextStyle(
          color: textPrimary,
          fontWeight: FontWeight.w700,
          fontSize: 12,
          fontFamily: 'Cairo',
        ),
        dataTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 12,
          fontFamily: 'Cairo',
        ),
        dividerThickness: 0.7,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryTeal,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            fontFamily: 'Cairo',
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primaryTeal,
          side: const BorderSide(color: borderColor),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            fontFamily: 'Cairo',
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cardBg,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: primaryTeal, width: 1.5),
        ),
        hintStyle: const TextStyle(color: textMuted, fontSize: 13),
        labelStyle: const TextStyle(color: textSecondary, fontSize: 13),
      ),
    );
  }

  static BoxDecoration cardDecoration({
    Color? borderColorOverride,
    double borderRadius = 14,
    Color? bgColor,
  }) {
    return BoxDecoration(
      color: bgColor ?? cardBg,
      borderRadius: BorderRadius.circular(borderRadius),
      border: Border.all(color: borderColorOverride ?? borderColor, width: 1),
    );
  }

  static BoxDecoration glassCardDecoration({
    Color? borderColor,
    double borderRadius = 14,
    Color? bgColor,
  }) =>
      cardDecoration(
        borderColorOverride: borderColor,
        borderRadius: borderRadius,
        bgColor: bgColor,
      );
}
