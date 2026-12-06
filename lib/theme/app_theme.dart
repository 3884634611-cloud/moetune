import 'package:flutter/material.dart';

import '../net/prefs.dart';

/// 一套可切换的 App 配色，对齐安卓 `ui/Theme.kt`。
/// [dark] 为 true 表示这是一套深色变体（同名品牌色的夜间版）。
class AppColorScheme {
  final String id;
  final String label;
  final Color primary;
  final Color secondary;
  final Color bg;
  final Color bgSecondary;
  final Color border;
  final Color hover;
  final Color searchBg;
  final Color shadow;
  final Color card;
  final Color text;
  final Color textMuted;
  final Color textFaint;
  final bool dark;

  const AppColorScheme({
    required this.id,
    required this.label,
    required this.primary,
    required this.secondary,
    required this.bg,
    required this.bgSecondary,
    required this.border,
    required this.hover,
    required this.searchBg,
    required this.shadow,
    this.card = Colors.white,
    this.text = const Color(0xFF333333),
    this.textMuted = const Color(0xFF666666),
    this.textFaint = const Color(0xFF999999),
    this.dark = false,
  });
}

/// 亮度模式：浅色 / 深色 / 跟随系统。
enum ThemeBrightnessMode { light, dark, system }

/// 粉 / 淡蓝 / 天青三套，每套各有一个夜间深色版；选择与亮度模式持久化到 Prefs。
class AppTheme extends ChangeNotifier with WidgetsBindingObserver {
  static const List<AppColorScheme> schemes = [
    AppColorScheme(
      id: 'pink',
      label: '粉色',
      primary: Color(0xFFFF69B4),
      secondary: Color(0xFFFFB6C1),
      bg: Color(0xFFFFF0F5),
      bgSecondary: Color(0xFFFFE6F0),
      border: Color(0xFFFFD9E6),
      hover: Color(0xFFFFE9F2),
      searchBg: Color(0xFFFFE9F2),
      shadow: Color(0x33FF69B4),
    ),
    AppColorScheme(
      id: 'blue',
      label: '淡蓝',
      primary: Color(0xFF5AA9F0),
      secondary: Color(0xFFBFE3FF),
      bg: Color(0xFFF0F7FF),
      bgSecondary: Color(0xFFE3F0FC),
      border: Color(0xFFCFE6F8),
      hover: Color(0xFFE9F3FD),
      searchBg: Color(0xFFE9F3FD),
      shadow: Color(0x335AA9F0),
    ),
    AppColorScheme(
      id: 'cyan',
      label: '天青',
      primary: Color(0xFF4FB8C4),
      secondary: Color(0xFFC8ECED),
      bg: Color(0xFFF2FAFA),
      bgSecondary: Color(0xFFE2F3F4),
      border: Color(0xFFCBE9EB),
      hover: Color(0xFFE9F5F6),
      searchBg: Color(0xFFE9F5F6),
      shadow: Color(0x334FB8C4),
    ),
    AppColorScheme(
      id: 'matcha',
      label: '抹茶绿',
      primary: Color(0xFF68A97A),
      secondary: Color(0xFFCBE7D2),
      bg: Color(0xFFF2F8F3),
      bgSecondary: Color(0xFFE6F3E9),
      border: Color(0xFFD2EBD9),
      hover: Color(0xFFECF6EE),
      searchBg: Color(0xFFECF6EE),
      shadow: Color(0x3368A97A),
    ),
    AppColorScheme(
      id: 'lavender',
      label: '薰衣草',
      primary: Color(0xFF8E86DB),
      secondary: Color(0xFFDCD8F8),
      bg: Color(0xFFF4F3FD),
      bgSecondary: Color(0xFFEAE8FB),
      border: Color(0xFFDAD6F6),
      hover: Color(0xFFEFEDFC),
      searchBg: Color(0xFFEFEDFC),
      shadow: Color(0x338E86DB),
    ),
    AppColorScheme(
      id: 'sunset',
      label: '落日橙',
      primary: Color(0xFFEF9259),
      secondary: Color(0xFFFBD9C2),
      bg: Color(0xFFFEF5ED),
      bgSecondary: Color(0xFFFDEBDD),
      border: Color(0xFFF8DCC6),
      hover: Color(0xFFFDF0E6),
      searchBg: Color(0xFFFDF0E6),
      shadow: Color(0x33EF9259),
    ),
    AppColorScheme(
      id: 'graphite',
      label: '石墨灰',
      primary: Color(0xFF78848F),
      secondary: Color(0xFFD5DBE1),
      bg: Color(0xFFF3F5F7),
      bgSecondary: Color(0xFFE9EDF0),
      border: Color(0xFFDCE2E7),
      hover: Color(0xFFEDF1F4),
      searchBg: Color(0xFFEDF1F4),
      shadow: Color(0x3378848F),
    ),
    AppColorScheme(
      id: 'bordeaux',
      label: '酒红',
      primary: Color(0xFFB15C6E),
      secondary: Color(0xFFEDC9D2),
      bg: Color(0xFFFBF2F4),
      bgSecondary: Color(0xFFF6E4E8),
      border: Color(0xFFF0D3DA),
      hover: Color(0xFFF9EBEE),
      searchBg: Color(0xFFF9EBEE),
      shadow: Color(0x33B15C6E),
    ),
  ];

  /// 与 [schemes] 一一对应的夜间深色版，id 保持一致，便于菜单打勾。
  static const Map<String, AppColorScheme> darkSchemes = {
    'pink': AppColorScheme(
      id: 'pink',
      label: '粉色',
      primary: Color(0xFFFF79C0),
      secondary: Color(0xFF5A2A40),
      bg: Color(0xFF170F13),
      bgSecondary: Color(0xFF21141B),
      border: Color(0xFF3A2331),
      hover: Color(0xFF2A1A23),
      searchBg: Color(0xFF21141B),
      shadow: Color(0x66000000),
      card: Color(0xFF1E1319),
      text: Color(0xFFF0E4EA),
      textMuted: Color(0xFFB3A0AC),
      textFaint: Color(0xFF7C6975),
      dark: true,
    ),
    'blue': AppColorScheme(
      id: 'blue',
      label: '淡蓝',
      primary: Color(0xFF74B7F2),
      secondary: Color(0xFF23405C),
      bg: Color(0xFF0C1219),
      bgSecondary: Color(0xFF121B27),
      border: Color(0xFF223247),
      hover: Color(0xFF1A2634),
      searchBg: Color(0xFF121B27),
      shadow: Color(0x66000000),
      card: Color(0xFF111A25),
      text: Color(0xFFE4EDF6),
      textMuted: Color(0xFF9DAEC3),
      textFaint: Color(0xFF6B7C90),
      dark: true,
    ),
    'cyan': AppColorScheme(
      id: 'cyan',
      label: '天青',
      primary: Color(0xFF5FCBD6),
      secondary: Color(0xFF1E3E42),
      bg: Color(0xFF0A1415),
      bgSecondary: Color(0xFF111F20),
      border: Color(0xFF1F3436),
      hover: Color(0xFF16292B),
      searchBg: Color(0xFF111F20),
      shadow: Color(0x66000000),
      card: Color(0xFF0F1D1E),
      text: Color(0xFFE0EFEF),
      textMuted: Color(0xFF9AB0B2),
      textFaint: Color(0xFF698082),
      dark: true,
    ),
    'matcha': AppColorScheme(
      id: 'matcha',
      label: '抹茶绿',
      primary: Color(0xFF7BC48D),
      secondary: Color(0xFF2A4433),
      bg: Color(0xFF0D1512),
      bgSecondary: Color(0xFF14201A),
      border: Color(0xFF233029),
      hover: Color(0xFF182621),
      searchBg: Color(0xFF14201A),
      shadow: Color(0x66000000),
      card: Color(0xFF12201A),
      text: Color(0xFFE4EFE7),
      textMuted: Color(0xFF93A79A),
      textFaint: Color(0xFF6A7E72),
      dark: true,
    ),
    'lavender': AppColorScheme(
      id: 'lavender',
      label: '薰衣草',
      primary: Color(0xFFA79FEC),
      secondary: Color(0xFF35315C),
      bg: Color(0xFF100F1B),
      bgSecondary: Color(0xFF181629),
      border: Color(0xFF2A2744),
      hover: Color(0xFF1D1A30),
      searchBg: Color(0xFF181629),
      shadow: Color(0x66000000),
      card: Color(0xFF16142A),
      text: Color(0xFFE8E6F5),
      textMuted: Color(0xFF9C98B5),
      textFaint: Color(0xFF6F6B8A),
      dark: true,
    ),
    'sunset': AppColorScheme(
      id: 'sunset',
      label: '落日橙',
      primary: Color(0xFFF7A76F),
      secondary: Color(0xFF4D3524),
      bg: Color(0xFF17110D),
      bgSecondary: Color(0xFF241913),
      border: Color(0xFF38271B),
      hover: Color(0xFF2B1E16),
      searchBg: Color(0xFF241913),
      shadow: Color(0x66000000),
      card: Color(0xFF211710),
      text: Color(0xFFF4E9E1),
      textMuted: Color(0xFFB39A89),
      textFaint: Color(0xFF806B5D),
      dark: true,
    ),
    'graphite': AppColorScheme(
      id: 'graphite',
      label: '石墨灰',
      primary: Color(0xFF99A6B2),
      secondary: Color(0xFF2F373E),
      bg: Color(0xFF0C0F12),
      bgSecondary: Color(0xFF161A1F),
      border: Color(0xFF232A31),
      hover: Color(0xFF1A1F25),
      searchBg: Color(0xFF161A1F),
      shadow: Color(0x66000000),
      card: Color(0xFF14181D),
      text: Color(0xFFE7EBEF),
      textMuted: Color(0xFF9AA5AF),
      textFaint: Color(0xFF6B757F),
      dark: true,
    ),
    'bordeaux': AppColorScheme(
      id: 'bordeaux',
      label: '酒红',
      primary: Color(0xFFCE7B8C),
      secondary: Color(0xFF452630),
      bg: Color(0xFF160D11),
      bgSecondary: Color(0xFF23141A),
      border: Color(0xFF35202A),
      hover: Color(0xFF271620),
      searchBg: Color(0xFF23141A),
      shadow: Color(0x66000000),
      card: Color(0xFF1F1218),
      text: Color(0xFFF1E6E9),
      textMuted: Color(0xFFAE969C),
      textFaint: Color(0xFF7C666D),
      dark: true,
    ),
  };

  AppColorScheme _light = schemes.first;
  ThemeBrightnessMode _brightnessMode = ThemeBrightnessMode.system;

  /// 当前生效的亮度模式（用户设置项）。
  ThemeBrightnessMode get brightnessMode => _brightnessMode;

  /// 是否按深色渲染：显式深色，或跟随系统且系统为深色。
  bool get isDark {
    if (_brightnessMode == ThemeBrightnessMode.dark) return true;
    if (_brightnessMode == ThemeBrightnessMode.light) return false;
    return WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
  }

  /// 当前实际使用的配色（浅色主题或它的夜间版）。
  AppColorScheme get scheme =>
      isDark ? (darkSchemes[_light.id] ?? _light) : _light;

  /// 用户选中的品牌色（不含明暗）。
  String get colorId => _light.id;

  Color get primary => scheme.primary;
  Color get secondary => scheme.secondary;
  Color get bg => scheme.bg;
  Color get bgSecondary => scheme.bgSecondary;
  Color get border => scheme.border;
  Color get hover => scheme.hover;
  Color get card => scheme.card;
  Color get searchBg => scheme.searchBg;
  Color get shadow => scheme.shadow;
  Color get text => scheme.text;
  Color get textMuted => scheme.textMuted;
  Color get textFaint => scheme.textFaint;

  static const String _key = 'theme';
  static const String _modeKey = 'theme_brightness';
  bool _attached = false;

  void load() {
    final id = Prefs.getString(_key);
    _light = schemes.firstWhere((s) => s.id == id, orElse: () => schemes.first);
    final m = Prefs.getString(_modeKey);
    _brightnessMode = ThemeBrightnessMode.values.firstWhere(
      (e) => e.name == m,
      orElse: () => ThemeBrightnessMode.system,
    );
    if (!_attached) {
      _attached = true;
      WidgetsBinding.instance.addObserver(this);
    }
    notifyListeners();
  }

  void apply(String id) {
    final next = schemes.firstWhere((s) => s.id == id, orElse: () => _light);
    _light = next;
    Prefs.putString(_key, id);
    notifyListeners();
  }

  void applyBrightnessMode(ThemeBrightnessMode mode) {
    _brightnessMode = mode;
    Prefs.putString(_modeKey, mode.name);
    notifyListeners();
  }

  /// 跟随系统模式下，系统深浅色切换时立即重绘。
  @override
  void didChangePlatformBrightness() {
    if (_brightnessMode == ThemeBrightnessMode.system) notifyListeners();
  }

  ThemeData get themeData {
    final s = scheme;
    final b = s.dark ? Brightness.dark : Brightness.light;
    return ThemeData(
      useMaterial3: true,
      brightness: b,
      scaffoldBackgroundColor: s.bg,
      canvasColor: s.card,
      primaryColor: s.primary,
      colorScheme: ColorScheme.fromSeed(
        seedColor: s.primary,
        brightness: b,
        surface: s.card,
      ),
      textTheme: TextTheme(
        bodyLarge: TextStyle(color: s.text),
        bodyMedium: TextStyle(color: s.text),
        bodySmall: TextStyle(color: s.textMuted),
      ),
    );
  }
}
