import 'package:flutter/services.dart';

/// 屏幕常亮开关（Android 侧走 FLAG_KEEP_SCREEN_ON，其他平台静默忽略）。
class ScreenAwake {
  static const _channel = MethodChannel('cn.moetune.music/screen');
  static bool _on = false;

  static Future<void> set(bool on) async {
    if (_on == on) return;
    _on = on;
    try {
      await _channel.invokeMethod('keepAwake', on);
    } catch (_) {
      // 平台未实现时忽略（桌面 / 测试环境）。
    }
  }
}
