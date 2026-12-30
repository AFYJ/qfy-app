import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ink = Color(0xFF1A0610);
const pink = Color(0xFFF50263);

/// اختيار المستخدم للمظهر، محفوظ على الهاتف
final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);

Future<void> loadTheme() async {
  try {
    final i = (await SharedPreferences.getInstance()).getInt('theme_mode');
    if (i != null && i >= 0 && i < ThemeMode.values.length) themeMode.value = ThemeMode.values[i];
  } catch (_) {}
}

Future<void> setTheme(ThemeMode mode) async {
  themeMode.value = mode;
  try {
    await (await SharedPreferences.getInstance()).setInt('theme_mode', mode.index);
  } catch (_) {}
}

/// شكل واحد لكل عناصر التطبيق
ThemeData theme(Brightness b) {
  final light = b == Brightness.light;
  final back = light ? Colors.white : ink;
  final raised = light ? Colors.white : const Color(0xFF2A0C1B);
  final field = light ? const Color(0xFFF6F0F3) : const Color(0xFF321323);
  final line = light ? const Color(0xFFEDE3E8) : const Color(0xFF3B1A2B);
  final scheme = ColorScheme.fromSeed(seedColor: pink, brightness: b).copyWith(
    primary: pink,
    onPrimary: Colors.white,
    surface: back,
    onSurface: light ? ink : const Color(0xFFFBEFF4),
    onSurfaceVariant: light ? const Color(0xFF6E5A64) : const Color(0xFFBFA9B4),
    surfaceContainerHighest: field,
    outlineVariant: line,
  );
  const radius = 10.0;
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
  const label = TextStyle(fontFamily: 'Plex', fontSize: 14, fontWeight: FontWeight.w600);
  OutlineInputBorder border([Color? c]) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(radius), borderSide: c == null ? BorderSide.none : BorderSide(color: c, width: 1.4));

  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Plex',
    colorScheme: scheme,
    scaffoldBackgroundColor: back,
    appBarTheme: AppBarTheme(
      backgroundColor: back,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(fontFamily: 'Plex', fontSize: 19, fontWeight: FontWeight.w700, color: scheme.onSurface),
    ),
    navigationBarTheme: NavigationBarThemeData(height: 58, backgroundColor: back, indicatorColor: Colors.transparent),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: raised, shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22)))),
    dialogTheme: DialogThemeData(backgroundColor: raised, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
    popupMenuTheme: PopupMenuThemeData(color: raised, surfaceTintColor: Colors.transparent, shape: shape),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: shape,
      backgroundColor: light ? ink : const Color(0xFFFBEFF4),
      contentTextStyle: TextStyle(fontFamily: 'Plex', fontSize: 14, color: light ? Colors.white : ink),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(64, 40), shape: shape, textStyle: label)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40), shape: shape, textStyle: label, foregroundColor: scheme.onSurface, side: BorderSide(color: line))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: shape, textStyle: label)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: field,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: border(),
      enabledBorder: border(),
      focusedBorder: border(pink),
    ),
    chipTheme: ChipThemeData(shape: shape, side: BorderSide(color: line), showCheckmark: false),
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
    listTileTheme: ListTileThemeData(subtitleTextStyle: TextStyle(fontFamily: 'Plex', fontSize: 13, color: scheme.onSurfaceVariant)),
    cardTheme: CardThemeData(color: back, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: line))),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: pink),
  );
}
