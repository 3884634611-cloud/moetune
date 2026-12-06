import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../net/prefs.dart';

/// 更新分发仓库：release 里挂 apk，App 读 `releases/latest` 比对构建号。
const String kUpdateRepo = '3884634611-cloud/moetune';

/// 当前构建号。每次发版必须与 `flutter build apk --build-number N` 的 N 一致；
/// 调试时可用 `--dart-define=APP_BUILD=2387` 覆盖，模拟"有新版"。
const int kAppBuild = int.fromEnvironment('APP_BUILD', defaultValue: 2390);

/// GitHub 最新 release 接口（公开仓库免 token）。
const String kUpdateApi =
    'https://api.github.com/repos/$kUpdateRepo/releases/latest';

/// 自动检查间隔：6 小时，避免每次冷启动都打一次接口。
const int _checkIntervalMs = 6 * 3600 * 1000;

const MethodChannel _sysChannel = MethodChannel('cn.moetune.music/screen');

/// 一条 release 的摘要。
class AppRelease {
  final int build;
  final String tag;
  final String notes;
  final String apkUrl;
  final int apkSize;

  AppRelease({
    required this.build,
    required this.tag,
    required this.notes,
    required this.apkUrl,
    required this.apkSize,
  });
}

/// Release 正文是 Markdown：只留可读行，去掉 #、**、`、- 这些标记，
/// 免得更新卡片里出现一堆符号。
String _cleanNotes(String raw) {
  final out = <String>[];
  for (final line in raw.split('\n')) {
    var l = line.trimRight();
    l = l.replaceAll(RegExp(r'^#{1,6}\s*'), '');
    l = l.replaceAll('**', '');
    l = l.replaceAll('`', '');
    if (l.startsWith('- ')) l = '· ${l.substring(2)}';
    if (l.trim().isEmpty) {
      if (out.isNotEmpty && out.last.isNotEmpty) out.add('');
      continue;
    }
    out.add(l);
  }
  while (out.isNotEmpty && out.last.isEmpty) {
    out.removeLast();
  }
  return out.join('\n');
}

/// 拉取最新 release；网络异常 / 没有 apk 资产时返回 null，不抛给调用方。
Future<AppRelease?> fetchLatestRelease() async {
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 8),
    headers: {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'moetune-app',
    },
  ));
  try {
    final res = await dio.get(kUpdateApi);
    final data = res.data;
    if (data is! Map) return null;
    final tag = (data['tag_name'] as String?) ?? '';
    final build = int.tryParse(tag.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (build <= 0) return null;
    final assets = (data['assets'] as List?) ?? const [];
    String apkUrl = '';
    var size = 0;
    for (final a in assets) {
      final name = (a['name'] as String?) ?? '';
      if (name.toLowerCase().endsWith('.apk')) {
        apkUrl = (a['browser_download_url'] as String?) ?? '';
        size = (a['size'] as int?) ?? 0;
        break;
      }
    }
    if (apkUrl.isEmpty) return null;
    return AppRelease(
      build: build,
      tag: tag,
      notes: ((data['body'] as String?) ?? '').trim(),
      apkUrl: apkUrl,
      apkSize: size,
    );
  } catch (_) {
    return null;
  } finally {
    dio.close();
  }
}

/// 冷启动自动检查：有新版才弹窗，6 小时内不重复骚扰。
Future<void> autoCheckUpdate(BuildContext context) async {
  final last = Prefs.getInt('update.lastCheck');
  final now = DateTime.now().millisecondsSinceEpoch;
  if (last > 0 && now - last < _checkIntervalMs) return;
  var release = await fetchLatestRelease();
  if (release == null) {
    // 冷启动瞬间网络常常还没就绪，6 秒后再试一次；仍不通就等下次启动。
    await Future<void>.delayed(const Duration(seconds: 6));
    release = await fetchLatestRelease();
  }
  if (release == null) return;
  await Prefs.putInt('update.lastCheck', now);
  if (release.build <= kAppBuild) return;
  if (!context.mounted) return;
  await showUpdateDialog(context, release);
}

/// 手动检查（长按标题触发）：无论有没有新版都有反馈。
Future<void> manualCheckUpdate(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(
    content: Text('正在检查更新…'),
    duration: Duration(seconds: 1),
  ));
  final release = await fetchLatestRelease();
  if (!context.mounted) return;
  if (release == null) {
    messenger.showSnackBar(const SnackBar(content: Text('检查失败：网络不通或仓库暂无 release')));
    return;
  }
  if (release.build <= kAppBuild) {
    messenger.showSnackBar(SnackBar(content: Text('已是最新版本（$kAppBuild）')));
    return;
  }
  await showUpdateDialog(context, release);
}

Future<void> showUpdateDialog(BuildContext context, AppRelease release) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(release: release),
  );
}

class _UpdateDialog extends StatefulWidget {
  final AppRelease release;
  const _UpdateDialog({required this.release});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _downloading = false;
  bool _installing = false;
  double _progress = 0;
  String? _error;
  String? _apkPath;

  String get _sizeText {
    final mb = widget.release.apkSize / 1024 / 1024;
    return mb <= 0 ? '' : '${mb.toStringAsFixed(1)} MB';
  }

  Future<void> _startDownload() async {
    setState(() {
      _downloading = true;
      _progress = 0;
      _error = null;
    });
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(minutes: 10),
      headers: {'User-Agent': 'moetune-app'},
    ));
    try {
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/moetune-${widget.release.build}.apk';
      final f = File(path);
      if (await f.exists()) await f.delete();
      await dio.download(
        widget.release.apkUrl,
        path,
        onReceiveProgress: (got, total) {
          if (!mounted) return;
          if (total > 0) setState(() => _progress = got / total);
        },
      );
      if (!mounted) return;
      _apkPath = path;
      setState(() => _downloading = false);
      await _install();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _error = '下载失败：$e';
      });
    } finally {
      dio.close();
    }
  }

  Future<void> _install() async {
    final path = _apkPath;
    if (path == null) return;
    setState(() {
      _installing = true;
      _error = null;
    });
    try {
      await _sysChannel.invokeMethod('installApk', path);
      if (!mounted) return;
      setState(() => _installing = false);
      Navigator.of(context).pop();
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _error = e.code == 'need_permission'
            ? '包已下载好，但系统还不允许本应用安装应用。\n'
                '已跳到设置页，把「允许安装未知应用」打开后回来点「安装」。'
            : '调起安装失败：${e.message}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _error = '调起安装失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.release;
    final notes = _cleanNotes(r.notes);
    final downloaded = _apkPath != null;
    return AlertDialog(
      title: Text('发现新版本 v${r.build}'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: SingleChildScrollView(
              child: Text(
                notes.isEmpty ? '（该版本未填写更新说明）' : notes,
                style: const TextStyle(fontSize: 13, height: 1.5),
              ),
            ),
          ),
          if (_sizeText.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('安装包 $_sizeText',
                style:
                    TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
          ],
          if (_downloading) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _progress == 0 ? null : _progress),
            const SizedBox(height: 6),
            Text('下载中 ${(_progress * 100).toStringAsFixed(0)}%',
                style: const TextStyle(fontSize: 12)),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!,
                style: TextStyle(
                    fontSize: 12, color: Theme.of(context).colorScheme.error)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: (_downloading || _installing)
              ? null
              : () => Navigator.of(context).pop(),
          child: const Text('稍后'),
        ),
        FilledButton(
          onPressed: (_downloading || _installing)
              ? null
              : (downloaded ? _install : _startDownload),
          child: Text(_downloading
              ? '下载 ${(_progress * 100).toStringAsFixed(0)}%'
              : _installing
                  ? '安装中'
                  : downloaded
                      ? '安装'
                      : '立即更新'),
        ),
      ],
    );
  }
}