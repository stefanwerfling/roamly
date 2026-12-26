import 'package:flutter/material.dart';

const accent = Color(0xffc8553d);

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: b,
    primary: dark ? const Color(0xffe7795f) : accent,
    surface: dark ? const Color(0xff1b2128) : const Color(0xfffffdf8),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? const Color(0xff12161b) : const Color(0xfff3efe6),
    chipTheme: const ChipThemeData(showCheckmark: false),
    bottomSheetTheme: const BottomSheetThemeData(showDragHandle: true),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? const Color(0xff1b2128) : const Color(0xfffffdf8),
      indicatorColor: scheme.primary.withValues(alpha: 0.18),
    ),
  );
}
