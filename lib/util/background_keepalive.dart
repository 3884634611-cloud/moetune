import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../net/prefs.dart';

/// 后台保活：Android 前台服务（dataSync）+ 部分唤醒锁，以及电池白名单 / 自启动引导。
///
/// - 下载、每日签到这类主 isolate 里的长任务，在切后台 / 锁屏后没有前台服务会被
///   OriginOS 等系统当成普通缓存进程清理，Dart 的定时器也随之冻结。
/// - 这里用引用计数管理原生前台服务：多个任务同时进行时只要还有任务就保持服务。
class BackgroundKeepAlive {
  static const MethodChannel _ch = MethodChannel('cn.moetune.music/keepalive');

  static int _holds = 0;
  static const String _kGuideAt = 'bg.guideAt';
  static const String _kNotifGuideAt = 'bg.notifGuideAt';

  /// 保持后台运行（首次调用会启动原生前台服务并持有唤醒锁）。
  static Future<void> begin(String title, {String text = ''}) async {
    if (!Platform.isAndroid) return;
    _holds++;
    try {
      await _ch.invokeMethod('start', {'title': title, 'text': text});
    } catch (_) {
      // 原生未实现 / 后台启动前台服务受限时静默忽略，不影响主流程。
    }
  }

  /// 刷新通知文案（进度变化时调用）。
  static Future<void> update(String title, {String text = ''}) async {
    if (!Platform.isAndroid || _holds <= 0) return;
    try {
      await _ch.invokeMethod('update', {'title': title, 'text': text});
    } catch (_) {}
  }

  /// 结束一次保持；引用计数归零才真正停止前台服务。
  static Future<void> end() async {
    if (!Platform.isAndroid) return;
    if (_holds > 0) _holds--;
    if (_holds > 0) return;
    try {
      await _ch.invokeMethod('stop');
    } catch (_) {}
  }

  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (!Platform.isAndroid) return true;
    try {
      return (await _ch.invokeMethod<bool>('isIgnoringBatteryOptimizations')) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod('requestIgnoreBatteryOptimizations');
    } catch (_) {}
  }

  static Future<void> openAutoStartSettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod('openAutoStartSettings');
    } catch (_) {}
  }

  /// 首屏引导：未加入电池白名单时每 3 天提示一次；通知权限被永久拒绝时给一次去设置入口。
  static Future<void> guideOnStart(BuildContext context) async {
    if (!Platform.isAndroid) return;
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final ignoring = await isIgnoringBatteryOptimizations();
      final last = Prefs.getInt(_kGuideAt);
      if (!ignoring &&
          now - last > const Duration(days: 3).inMilliseconds &&
          context.mounted) {
        Prefs.putInt(_kGuideAt, now);
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('防止后台被清理'),
            content: const Text(
              '元音播放音乐、下载歌曲和每日签到需要在后台保持运行。'
              '系统默认会在锁屏后清理后台，建议完成以下设置：\n\n'
              '1. 忽略电池优化（允许后台高耗电）\n'
              '2. 开启自启动 / 关联启动\n'
              '3. 在最近任务里锁定元音',
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  requestIgnoreBatteryOptimizations();
                },
                child: const Text('忽略电池优化'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  openAutoStartSettings();
                },
                child: const Text('自启动设置'),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('稍后'),
              ),
            ],
          ),
        );
      }

      final status = await Permission.notification.status;
      final lastNotif = Prefs.getInt(_kNotifGuideAt);
      if (status.isPermanentlyDenied &&
          now - lastNotif > const Duration(days: 7).inMilliseconds &&
          context.mounted) {
        Prefs.putInt(_kNotifGuideAt, now);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('通知权限已被关闭，消息栏媒体卡片会看不到'),
            action: SnackBarAction(
              label: '去开启',
              onPressed: openAppSettings,
            ),
          ),
        );
      }
    } catch (_) {}
  }
}