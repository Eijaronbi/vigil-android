import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Terminal palette (matches the vigil-terminal-app.html template):
/// black backgrounds, IBM Plex Mono + Sans, green `#00FF41` accent.
abstract final class AppTheme {
  static const bg = Color(0xFF0A0A0A);
  static const surface = Color(0xFF111111);
  static const surface2 = Color(0xFF1A1A1A);
  static const text = Color(0xFFE0E0E0);
  static const dim = Color(0xFF707070);
  static const accent = Color(0xFF00FF41);
  static const accentDim = Color(0x2600FF41); // rgba(0,255,65,.15)
  static const amber = Color(0xFFFFB000);
  static const red = Color(0xFFFF4444);
  static const border = Color(0xFF222222);

  static const textStyle = TextStyle(fontSize: 13, color: text);

  static final mono = GoogleFonts.ibmPlexMono().fontFamily;
  static final sans = GoogleFonts.ibmPlexSans().fontFamily;

  static ThemeData get light => ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: const ColorScheme.dark(
          primary: accent,
          secondary: amber,
          error: red,
          surface: surface,
          onSurface: Color(0xFFE0E0E0),
        ),
        fontFamily: GoogleFonts.ibmPlexSans().fontFamily,
        switchTheme: SwitchThemeData(
          trackColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.selected) ? accentDim : surface2,
          ),
          trackOutlineColor:
              WidgetStateProperty.resolveWith((states) => states
                      .contains(WidgetState.selected)
                  ? accent
                  : border),
          thumbColor: WidgetStateProperty.resolveWith((states) => states
                  .contains(WidgetState.selected)
              ? accent
              : dim),
          thumbIcon: const WidgetStatePropertyAll(Icon(null)),
          trackOutlineWidth: const WidgetStatePropertyAll(1),
        ),
        dividerTheme: const DividerThemeData(color: border),
        cardTheme: const CardThemeData(
          color: surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(6)),
            side: BorderSide(color: border),
          ),
        ),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: surface,
          labelStyle: TextStyle(color: dim, fontSize: 12),
          hintStyle: TextStyle(color: dim, fontSize: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(4)),
            borderSide: BorderSide(color: border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(4)),
            borderSide: BorderSide(color: border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(4)),
            borderSide: BorderSide(color: accent),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: bg,
            elevation: 0,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(4)),
            ),
            textStyle: const TextStyle(
                fontWeight: FontWeight.bold, letterSpacing: 1),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: accent,
            side: const BorderSide(color: border),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(4)),
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: accent),
        ),
        chipTheme: const ChipThemeData(
          backgroundColor: surface,
          selectedColor: accent,
          side: BorderSide(color: border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(4)),
          ),
          labelStyle: TextStyle(color: dim, fontSize: 12),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: surface,
          indicatorColor: bg,
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              color: states.contains(WidgetState.selected) ? accent : dim,
              fontSize: 10,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.5,
            ),
          ),
          iconTheme: WidgetStateProperty.resolveWith(
            (states) => IconThemeData(
              color: states.contains(WidgetState.selected) ? accent : dim,
            ),
          ),
        ),
        textTheme: TextTheme(
          bodyMedium: const TextStyle(color: AppTheme.text, fontSize: 13),
          bodySmall: const TextStyle(color: AppTheme.dim, fontSize: 11),
          titleMedium: TextStyle(
              fontFamily: GoogleFonts.ibmPlexMono().fontFamily,
              color: AppTheme.text,
              fontSize: 15),
        ),
      );
}

