import 'package:flutter/material.dart';

/// Gören Göz — Glassmorphism + Mor/İndigo tasarım sistemi.
class AppColors {
  AppColors._();

  // Zeminler
  static const bg = Color(0xFF0B0A1A); // ana koyu indigo-siyah
  static const bgTop = Color(0xFF1A1438); // gradyan üst
  static const bgBottom = Color(0xFF070610); // gradyan alt

  // Vurgu (mor / indigo)
  static const accent = Color(0xFF8B5CF6); // ana mor
  static const accentBright = Color(0xFFB794FF); // açık mor
  static const accentDeep = Color(0xFF6D28D9); // koyu mor
  static const glowA = Color(0xFF7C3AED); // ışıltı 1
  static const glowB = Color(0xFF5B7CFA); // ışıltı 2 (indigo)

  // Durum renkleri
  static const success = Color(0xFF34D399); // zümrüt
  static const danger = Color(0xFFFB5C7D); // mercan-kırmızı

  // Metin
  static const textPrimary = Color(0xFFF5F3FF);
  static const textMuted = Color(0xB3FFFFFF); // %70
  static const textFaint = Color(0x66FFFFFF); // %40
}

class AppGradients {
  AppGradients._();

  static const background = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [AppColors.bgTop, AppColors.bgBottom],
  );

  static const accent = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF7C3AED), Color(0xFFB14DFF)],
  );

  static const accentSoft = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF6D5DFA), Color(0xFFA855F7)],
  );
}

class AppTheme {
  AppTheme._();

  static ThemeData get dark {
    final base =
        ColorScheme.fromSeed(seedColor: AppColors.accent, brightness: Brightness.dark);
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppColors.bg,
      colorScheme: base.copyWith(
        primary: AppColors.accent,
        secondary: AppColors.accentBright,
        surface: AppColors.bg,
      ),
      iconTheme: const IconThemeData(color: AppColors.textPrimary),
      textTheme: const TextTheme(
        titleLarge: TextStyle(
          color: AppColors.textPrimary,
          fontSize: 28,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
        bodyLarge: TextStyle(color: AppColors.textPrimary, fontSize: 18),
        bodyMedium: TextStyle(color: AppColors.textMuted, fontSize: 15),
      ),
    );
  }
}
