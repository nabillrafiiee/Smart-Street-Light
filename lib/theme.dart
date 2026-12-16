import 'package:flutter/material.dart';

/// One accent: sodium amber, used only for lamp light. Red only for faults.
abstract final class Palette {
  static const bg = Color(0xFF0C0E11);
  static const surface = Color(0xFF14171B);
  static const surfaceRaised = Color(0xFF1A1E23);
  static const line = Color(0xFF242930);
  static const text = Color(0xFFE7E9EC);
  static const textMuted = Color(0xFF8B929C);
  static const textFaint = Color(0xFF5B626C);

  static const sodium = Color(0xFFF2A93B);
  static const ok = Color(0xFF4CC38A);
  static const fault = Color(0xFFF0604D);
  static const rain = Color(0xFF6AB0DE);
  static const reference = Color(0xFF8B929C);
}

const _sans = 'Plex Sans';
const _mono = 'Plex Mono';

abstract final class Txt {
  static TextStyle readout(double size, {Color color = Palette.text, FontWeight weight = FontWeight.w500}) =>
      TextStyle(
        fontFamily: _mono,
        fontSize: size,
        fontWeight: weight,
        color: color,
        height: 1.0,
        letterSpacing: -0.02 * size,
      );

  static TextStyle label({Color color = Palette.textMuted}) => TextStyle(
        fontFamily: _sans,
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        color: color,
        letterSpacing: 0.1,
      );

  static TextStyle body({Color color = Palette.text, double size = 14.5, FontWeight weight = FontWeight.w400}) =>
      TextStyle(fontFamily: _sans, fontSize: size, fontWeight: weight, color: color, height: 1.35);

  static TextStyle title({double size = 17}) =>
      TextStyle(fontFamily: _sans, fontSize: size, fontWeight: FontWeight.w600, color: Palette.text, height: 1.2);
}

ThemeData buildTheme() {
  final base = ThemeData(brightness: Brightness.dark, useMaterial3: true, fontFamily: _sans);
  final scheme = const ColorScheme.dark(
    primary: Palette.sodium,
    onPrimary: Color(0xFF1C1300),
    secondary: Palette.sodium,
    surface: Palette.bg,
    onSurface: Palette.text,
    onSurfaceVariant: Palette.textMuted,
    outline: Palette.line,
    outlineVariant: Palette.line,
    error: Palette.fault,
  );

  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: Palette.bg,
    textTheme: base.textTheme.apply(
      fontFamily: _sans,
      bodyColor: Palette.text,
      displayColor: Palette.text,
    ),
    dividerTheme: const DividerThemeData(color: Palette.line, thickness: 1, space: 1),
    splashFactory: NoSplash.splashFactory,
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Palette.bg,
      indicatorColor: Palette.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => Txt.label(
          color: states.contains(WidgetState.selected) ? Palette.text : Palette.textFaint,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 22,
          color: states.contains(WidgetState.selected) ? Palette.text : Palette.textFaint,
        ),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        side: const WidgetStatePropertyAll(BorderSide(color: Palette.line)),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? Palette.surfaceRaised : Colors.transparent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? Palette.text : Palette.textMuted,
        ),
        textStyle: WidgetStatePropertyAll(Txt.label()),
      ),
    ),
  );
}
