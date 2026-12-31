import 'package:shared_preferences/shared_preferences.dart';

/// 本地持久化封装，对齐安卓 `net/Prefs.kt`（SharedPreferences "moetune"）。
/// shared_preferences 为异步 API，读取在状态层初始化时 await 一次后缓存。
class Prefs {
  static const String _prefix = 'moetune.';
  static SharedPreferences? _prefs;

  static Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  static SharedPreferences get _sp {
    final p = _prefs;
    if (p == null) {
      throw StateError('Prefs.init() 尚未完成');
    }
    return p;
  }

  static String getString(String key, [String def = '']) =>
      _sp.getString(_prefix + key) ?? def;

  static Future<void> putString(String key, String value) =>
      _sp.setString(_prefix + key, value);

  static int getInt(String key, [int def = 0]) =>
      _sp.getInt(_prefix + key) ?? def;

  static Future<void> putInt(String key, int value) =>
      _sp.setInt(_prefix + key, value);

  static bool getBool(String key, [bool def = false]) =>
      _sp.getBool(_prefix + key) ?? def;

  static Future<void> putBool(String key, bool value) =>
      _sp.setBool(_prefix + key, value);

  static Future<void> remove(String key) => _sp.remove(_prefix + key);
}
