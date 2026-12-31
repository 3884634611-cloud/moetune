import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import '../player/player_store.dart';

/// 车机版（`--dart-define=CAR_BUILD=true` 构建）与 FCE 车机壳层之间的原生桥。
///
/// 三个通道都由 `cn.moetune.music` 车机壳层（MainActivity / WheelBridge / SourceBridge）提供：
/// - `cn.moetune.music/wheel`  ：方控按键事件（onKey: keyCode/action/target）
/// - `cn.moetune.music/source` ：音源抢占（activate / deactivate / probe）
/// - `cn.moetune.music/nav`    ：backToDesktop 退回车机桌面
///
/// 手机版不会调用 [init]，这些通道在手机上也不存在，调不到就静默忽略。
class CarBridge {
  static const MethodChannel _wheel = MethodChannel('cn.moetune.music/wheel');
  static const MethodChannel _source = MethodChannel('cn.moetune.music/source');
  static const MethodChannel _nav = MethodChannel('cn.moetune.music/nav');

  static bool _inited = false;
  static bool _sourceHeld = false;

  /// 在 `runApp` 之前调用一次（仅车机版）。
  static void init(PlayerStore store) {
    if (_inited || !Platform.isAndroid) return;
    _inited = true;

    _wheel.setMethodCallHandler((call) async {
      if (call.method == 'onKey') {
        final args = (call.arguments as Map?) ?? const {};
        final keyCode = (args['keyCode'] as num?)?.toInt() ?? -1;
        final action = (args['action'] as num?)?.toInt() ?? -1;
        // KeyEvent.ACTION_DOWN = 0：只在按下时触发一次，避免抬起重复切歌。
        if (action == 0) _handleKey(keyCode, store);
      }
      return null;
    });

    // 播放开始 → 向车机申请「本 App 音源」；暂停 → 释放。
    store.addListener(() => _syncSource(store.isPlaying));
    _syncSource(store.isPlaying);
  }

  /// 安卓 KeyEvent 键码（android.view.KeyEvent）→ 播放控制。
  static void _handleKey(int keyCode, PlayerStore store) {
    switch (keyCode) {
      case 87: // KEYCODE_MEDIA_NEXT
        store.next();
      case 88: // KEYCODE_MEDIA_PREVIOUS
        store.prev();
      case 85: // KEYCODE_MEDIA_PLAY_PAUSE
      case 79: // KEYCODE_HEADSETHOOK（耳机/方控单键）
        store.toggle();
      case 126: // KEYCODE_MEDIA_PLAY
        if (!store.isPlaying) store.toggle();
      case 127: // KEYCODE_MEDIA_PAUSE
      case 86: // KEYCODE_MEDIA_STOP
        if (store.isPlaying) store.toggle();
    }
  }

  static Future<void> _syncSource(bool playing) async {
    if (playing == _sourceHeld) return;
    _sourceHeld = playing;
    try {
      await _source.invokeMethod(playing ? 'activate' : 'deactivate');
    } catch (_) {
      // 非 FCE 车机 / 通道不可用时忽略
    }
  }

  /// 退回车机桌面（原生 moveTaskToBack）。
  static Future<void> backToDesktop() async {
    try {
      await _nav.invokeMethod('backToDesktop');
    } catch (_) {}
  }
}
