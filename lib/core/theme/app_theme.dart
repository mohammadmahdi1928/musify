import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

class MusifyPalette extends ThemeExtension<MusifyPalette> {
  const MusifyPalette({
    required this.accent,
    required this.onAccent,
    required this.accentContainer,
    required this.onAccentContainer,
    required this.surfaceTonal,
    required this.surfaceElevated,
    required this.borderSubtle,
  });

  final Color accent;
  final Color onAccent;
  final Color accentContainer;
  final Color onAccentContainer;
  final Color surfaceTonal;
  final Color surfaceElevated;
  final Color borderSubtle;

  @override
  MusifyPalette copyWith({
    Color? accent,
    Color? onAccent,
    Color? accentContainer,
    Color? onAccentContainer,
    Color? surfaceTonal,
    Color? surfaceElevated,
    Color? borderSubtle,
  }) {
    return MusifyPalette(
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      accentContainer: accentContainer ?? this.accentContainer,
      onAccentContainer: onAccentContainer ?? this.onAccentContainer,
      surfaceTonal: surfaceTonal ?? this.surfaceTonal,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      borderSubtle: borderSubtle ?? this.borderSubtle,
    );
  }

  @override
  MusifyPalette lerp(covariant ThemeExtension<MusifyPalette>? other, double t) {
    if (other is! MusifyPalette) return this;
    return MusifyPalette(
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      accentContainer: Color.lerp(accentContainer, other.accentContainer, t)!,
      onAccentContainer: Color.lerp(onAccentContainer, other.onAccentContainer, t)!,
      surfaceTonal: Color.lerp(surfaceTonal, other.surfaceTonal, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
    );
  }
}

class AppTheme {
  static const double radiusThumb = 8.0;
  static const double radiusCard = 16.0;
  static const double radiusPill = 24.0;

  static ThemeData light({bool isPersian = false}) {
    const scheme = ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF0F7B48),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFCDEFD9),
      onPrimaryContainer: Color(0xFF062E19),
      secondary: Color(0xFF446352),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: Color(0xFFD9E6DD),
      onSecondaryContainer: Color(0xFF152A1E),
      tertiary: Color(0xFF9A4D00),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFFFE4C4),
      onTertiaryContainer: Color(0xFF3A1A00),
      error: Color(0xFFBA1A1A),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFFFDAD6),
      onErrorContainer: Color(0xFF410002),
      surface: Color(0xFFF7F8F5),
      onSurface: Color(0xFF141815),
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFF1F3EE),
      surfaceContainer: Color(0xFFECEFE9),
      surfaceContainerHigh: Color(0xFFE2E7DF),
      surfaceContainerHighest: Color(0xFFD8DFD4),
      onSurfaceVariant: Color(0xFF465249),
      outline: Color(0xFF6B786E),
      outlineVariant: Color(0xFFCBD4CC),
      shadow: Color(0xFF000000),
      scrim: Color(0xFF000000),
      inverseSurface: Color(0xFF282E2A),
      onInverseSurface: Color(0xFFF1F3EE),
      inversePrimary: Color(0xFF2FD17E),
    );

    const palette = MusifyPalette(
      accent: Color(0xFF9A4D00),
      onAccent: Color(0xFFFFFFFF),
      accentContainer: Color(0xFFFFE4C4),
      onAccentContainer: Color(0xFF3A1A00),
      surfaceTonal: Color(0xFFECEFE9),
      surfaceElevated: Color(0xFFFFFFFF),
      borderSubtle: Color(0xFFD0D8D1),
    );

    return _buildTheme(scheme, palette, isPersian: isPersian);
  }

  static ThemeData dark({bool isPersian = false}) {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFF2FD17E),
      onPrimary: Color(0xFF042111),
      primaryContainer: Color(0xFF124D2F),
      onPrimaryContainer: Color(0xFFCDEFD9),
      secondary: Color(0xFF9FC3AE),
      onSecondary: Color(0xFF0B2418),
      secondaryContainer: Color(0xFF233B2E),
      onSecondaryContainer: Color(0xFFD9E6DD),
      tertiary: Color(0xFFF5B74F),
      onTertiary: Color(0xFF1B1200),
      tertiaryContainer: Color(0xFF4B3000),
      onTertiaryContainer: Color(0xFFFFE4C4),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF690005),
      errorContainer: Color(0xFF93000A),
      onErrorContainer: Color(0xFFFFDAD6),
      surface: Color(0xFF111312),
      onSurface: Color(0xFFECEEEC),
      surfaceContainerLowest: Color(0xFF0C0E0D),
      surfaceContainerLow: Color(0xFF161917),
      surfaceContainer: Color(0xFF1A1E1C),
      surfaceContainerHigh: Color(0xFF232926),
      surfaceContainerHighest: Color(0xFF2D3430),
      onSurfaceVariant: Color(0xFFB5BEB7),
      outline: Color(0xFF7D8880),
      outlineVariant: Color(0xFF313934),
      shadow: Color(0xFF000000),
      scrim: Color(0xFF000000),
      inverseSurface: Color(0xFFECEEEC),
      onInverseSurface: Color(0xFF141815),
      inversePrimary: Color(0xFF0F7B48),
    );

    const palette = MusifyPalette(
      accent: Color(0xFFF5B74F),
      onAccent: Color(0xFF1B1200),
      accentContainer: Color(0xFF4B3000),
      onAccentContainer: Color(0xFFFFE4C4),
      surfaceTonal: Color(0xFF1A1E1C),
      surfaceElevated: Color(0xFF232926),
      borderSubtle: Color(0xFF2D3530),
    );

    return _buildTheme(scheme, palette, isPersian: isPersian);
  }

  static ThemeData _buildTheme(
    ColorScheme scheme,
    MusifyPalette palette, {
    bool isPersian = false,
  }) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      fontFamily: isPersian ? 'Estedad' : null,
      fontFamilyFallback: const ['Estedad'],
      extensions: [palette],
    );

    final baseTextTheme = base.textTheme.apply(
      fontFamily: isPersian ? 'Estedad' : null,
      fontFamilyFallback: const ['Estedad'],
    );

    final textTheme = baseTextTheme.copyWith(
      headlineMedium: baseTextTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: isPersian ? 0 : -0.4,
        color: scheme.onSurface,
      ),
      headlineSmall: baseTextTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: isPersian ? 0 : -0.3,
        color: scheme.onSurface,
      ),
      titleLarge: baseTextTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: isPersian ? 0 : -0.2,
        color: scheme.onSurface,
      ),
      titleMedium: baseTextTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      bodyMedium: baseTextTheme.bodyMedium?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
      bodySmall: baseTextTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    );

    return base.copyWith(
      textTheme: textTheme,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainer,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusCard),
          side: BorderSide(color: palette.borderSubtle, width: 1),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusPill),
        ),
        side: BorderSide(color: palette.borderSubtle),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainer,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusCard),
          borderSide: BorderSide(color: palette.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusCard),
          borderSide: BorderSide(color: palette.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusCard),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusPill),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusPill),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        indicatorColor: scheme.primaryContainer,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        indicatorColor: scheme.primaryContainer,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusCard),
        ),
      ),
    );
  }
}

extension MusifyThemeContext on BuildContext {
  MusifyPalette get musifyPalette =>
      Theme.of(this).extension<MusifyPalette>()!;
}
