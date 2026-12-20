import 'package:material_ui/material_ui.dart';

/// Look shared by every dashboard screen. Screens use theme colors only, so
/// light and dark mode both work.
ThemeData dashboardTheme(Brightness brightness) {
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xFF2F5D8C),
    brightness: brightness,
  );
  return ThemeData(
    colorScheme: colors,
    visualDensity: VisualDensity.compact,
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
      isDense: true,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.outlineVariant),
      ),
    ),
  );
}
