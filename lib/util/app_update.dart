import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../net/prefs.dart';

/// 更新分发仓库：release 里挂 apk（安卓）/ ipa（iOS 自签），App 读 `releases/latest` 比对构建号。
const String kUpdateRepo = '3884634611-cloud/moetune';

/// 当前构建号。每次发版必须与 `flutter build apk --build-number N` 的 N 一致；
/// iOS 侧没有 build-number，构建时用 `--dart-define=APP_BUILD=N` 传入（默认同下）。
/// 调试时同样可用 `--dart-define=APP_BUILD=2387` 模拟"有新版"。
const int kAppBuild = int.fromEnvironment('APP_BUILD', defaultValue: 2409);

/// 车机版标记：`--dart-define=CAR_BUILD=true` 构建（armeabi-v7a / 横屏 / 车机壳层）。
/// 车机版只认 release 里挂了 `*_car*.apk` 的版本，手机版照旧读 releases/latest。
const bool kCarBuild = bool.fromEnvironment('CAR_BUILD', defaultValue: false);

/// GitHub 最新 release 接口（公开仓库免 token）。
const String kUpdateApi =
    'https://api.github.com/repos/$kUpdateRepo/releases/latest';

/// 车机版用：拉 release 列表自己筛带 `_car` 安装包的那条。
const String kUpdateReleasesApi =
    'https://api.github.com/repos/$kUpdateRepo/releases?per_page=30';

/// 自动检查间隔：6 小时，避免每次冷启动都打一次接口。
const int _checkIntervalMs = 6 * 3600 * 1000;

const MethodChannel _sysChannel = MethodChannel('cn.moetune.music/screen');

/// 一条 release 的摘要。
class AppRelease {
  final int build;
  final String tag;
  final String notes;

  /// 安卓安装包（apk）；没有就是空串。
  final String apkUrl;
  final int apkSize;

  /// iOS 安装包（ipa）；没有就是空串。侧载不能自动装，只用来判断"这版有没有 iOS 包"。
  final String ipaUrl;
  final int ipaSize;

  /// release 网页地址，iOS 上点「去仓库」直接开这个。
  final String pageUrl;

  AppRelease({
    required this.build,
    required this.tag,
    required this.notes,
    required this.apkUrl,
    required this.apkSize,
    this.ipaUrl = '',
    this.ipaSize = 0,
    this.pageUrl = '',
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

/// 拉取最新 release；网络异常时返回 null，不抛给调用方。
///
/// 不强制要求有 apk：iOS 只看这条 release 能不能打开仓库页，
/// 所以只要 tag 能解析出构建号就算有效。
Future<AppRelease?> fetchLatestRelease({void Function(String)? onError}) async {
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 8),
    headers: {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'moetune-app',
    },
  ));
  try {
    if (kCarBuild) return await _fetchCarRelease(dio);
    final res = await dio.get(kUpdateApi);
    final data = res.data;
    if (data is! Map) return null;
    final tag = (data['tag_name'] as String?) ?? '';
    final build = int.tryParse(tag.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (build <= 0) return null;
    final assets = (data['assets'] as List?) ?? const [];
    var apkUrl = '';
    var apkSize = 0;
    var ipaUrl = '';
    var ipaSize = 0;
    for (final a in assets) {
      final name = ((a['name'] as String?) ?? '').toLowerCase();
      final url = (a['browser_download_url'] as String?) ?? '';
      final size = (a['size'] as int?) ?? 0;
      if (apkUrl.isEmpty && name.endsWith('.apk')) {
        apkUrl = url;
        apkSize = size;
      } else if (ipaUrl.isEmpty && name.endsWith('.ipa')) {
        ipaUrl = url;
        ipaSize = size;
      }
    }
    final pageUrl = (data['html_url'] as String?) ?? '';
    // 安卓必须有 apk 才提示；iOS 只要有仓库页就能引导去下载。
    if (Platform.isAndroid && apkUrl.isEmpty) return null;
    if (pageUrl.isEmpty && apkUrl.isEmpty) return null;
    return AppRelease(
      build: build,
      tag: tag,
      notes: ((data['body'] as String?) ?? '').trim(),
      apkUrl: apkUrl,
      apkSize: apkSize,
      ipaUrl: ipaUrl,
      ipaSize: ipaSize,
      pageUrl: pageUrl,
    );
  } catch (e) {
    onError?.call(e.toString());
    return null;
  } finally {
    dio.close();
  }
}

/// 车机版：从 release 列表里挑「构建号最大且挂了车机包（文件名含 `_car`、以 .apk 结尾）」的那条。
/// 手机版 release 的 apk 是 arm64 的，车机（v7a）装了也起不来，所以必须按文件名区分。
Future<AppRelease?> _fetchCarRelease(Dio dio) async {
  final res = await dio.get(kUpdateReleasesApi);
  final list = res.data;
  if (list is! List) return null;
  AppRelease? best;
  for (final item in list) {
    if (item is! Map) continue;
    final tag = (item['tag_name'] as String?) ?? '';
    final build = int.tryParse(tag.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (build <= 0) continue;
    var apkUrl = '';
    var apkSize = 0;
    for (final a in ((item['assets'] as List?) ?? const [])) {
      if (a is! Map) continue;
      final name = ((a['name'] as String?) ?? '').toLowerCase();
      if (apkUrl.isEmpty && name.contains('_car') && name.endsWith('.apk')) {
        apkUrl = (a['browser_download_url'] as String?) ?? '';
        apkSize = (a['size'] as int?) ?? 0;
      }
    }
    if (apkUrl.isEmpty) continue;
    if (best == null || build > best.build) {
      best = AppRelease(
        build: build,
        tag: tag,
        notes: ((item['body'] as String?) ?? '').trim(),
        apkUrl: apkUrl,
        apkSize: apkSize,
        pageUrl: (item['html_url'] as String?) ?? '',
      );
    }
  }
  return best;
}

/// 冷启动自动检查：有新版才弹窗，6 小时内不重复骚扰。
///
/// 节流只针对「同一版本已弹过窗」：以前只要接口请求成功（哪怕当时还是旧版）
/// 就写 lastCheck 锁 6 小时，导致发版后 6 小时内启动过的用户都收不到提示。
/// 现在只有真正弹过更新窗才记时间，一旦远端 build 变大立刻提示；
/// 同样网络失败不写任何时间戳，下次冷启动会继续重试。
Future<void> autoCheckUpdate(BuildContext context) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  var release = await fetchLatestRelease();
  if (release == null) {
    // 冷启动瞬间网络常常还没就绪，6 秒后再试一次；仍不通就等下次启动。
    await Future<void>.delayed(const Duration(seconds: 6));
    release = await fetchLatestRelease();
  }
  if (release == null) return;
  if (release.build <= kAppBuild) {
    await Prefs.putInt('update.lastCheck', now);
    return;
  }
  final lastPromptBuild = Prefs.getInt('update.lastPromptBuild');
  final lastPromptTime = Prefs.getInt('update.lastPromptTime');
  if (lastPromptBuild == release.build &&
      lastPromptTime > 0 &&
      now - lastPromptTime < _checkIntervalMs) {
    return;
  }
  await Prefs.putInt('update.lastPromptBuild', release.build);
  await Prefs.putInt('update.lastPromptTime', now);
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
  String? netError;
  final release = await fetchLatestRelease(onError: (e) => netError = e);
  if (!context.mounted) return;
  if (release == null) {
    final detail = netError == null ? '仓库暂无 release' : '无法连接 GitHub：$netError';
    messenger.showSnackBar(SnackBar(content: Text('检查失败：$detail')));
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

  /// iOS 下载好的 ipa 本机路径（存到 App 的 Documents，文件 App 可见）。
  String? _ipaPath;

  /// iOS 不能装自签包，只能下载后在 App 内导出再重签侧载。
  bool get _isIOS => !Platform.isAndroid;

  String get _sizeText {
    final bytes = _isIOS ? widget.release.ipaSize : widget.release.apkSize;
    final mb = bytes / 1024 / 1024;
    return mb <= 0 ? '' : '${mb.toStringAsFixed(1)} MB';
  }

  /// 仓库发布页（弹窗里常驻展示，随时可复制）。
  String get _repoUrl => widget.release.pageUrl.isNotEmpty
      ? widget.release.pageUrl
      : 'https://github.com/$kUpdateRepo/releases';

  /// 安装包直链（ipa / apk），弹窗里常驻展示，随时可复制到 Safari 下载。
  String get _pkgUrl => _isIOS ? widget.release.ipaUrl : widget.release.apkUrl;

  Future<void> _openRepo() async {
    final url = _repoUrl;
    try {
      await _sysChannel.invokeMethod('openUrl', url);
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => _error = '自动打开浏览器失败：${e.message}，可点下面「复制链接」到 Safari 打开');
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '自动打开浏览器失败：$e，可点下面「复制链接」到 Safari 打开');
    }
  }

  Future<void> _copyLink(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _error = '$what已复制，去 Safari 粘贴打开即可');
  }

  /// iOS：App 内直接下载 ipa 到 Documents，下完自动拉起系统分享面板导出。
  /// 以前 iOS 只调 openUrl 去仓库页，而 iOS 端根本没注册 cn.moetune.music/screen 通道，
  /// 点了毫无反应；现在下载、保存、分享都在 App 内走通。
  Future<void> _startIosDownload() async {
    final url = widget.release.ipaUrl;
    if (url.isEmpty) {
      setState(() => _error = '该版本没有挂 ipa 安装包，稍后再试或去仓库页手动下载');
      return;
    }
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
      final dir = await getApplicationDocumentsDirectory();
      final path = '${dir.path}/yuanyin_${widget.release.build}_unsigned.ipa';
      final f = File(path);
      if (await f.exists()) await f.delete();
      await dio.download(
        url,
        path,
        onReceiveProgress: (got, total) {
          if (!mounted) return;
          if (total > 0) setState(() => _progress = got / total);
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _progress = 1;
        _ipaPath = path;
      });
      await _shareIpa();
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

  /// iOS：把下好的 ipa 交给系统分享面板（存到「文件」/ AirDrop / 发给重签工具）。
  Future<void> _shareIpa() async {
    final path = _ipaPath;
    if (path == null) return;
    try {
      await _sysChannel.invokeMethod('shareFile', path);
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(
          () => _error = '导出失败：${e.message}\n安装包已存到「文件」App → 我的 iPhone → 元音');
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '导出失败：$e\n安装包已存到「文件」App → 我的 iPhone → 元音');
    }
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
      final path = '${dir.path}/元音-${widget.release.build}.apk';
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

  Widget _linkRow(BuildContext context, String label, String url) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(
                        fontSize: 11, color: Theme.of(context).hintColor)),
                SelectableText(
                  url,
                  style: TextStyle(
                      fontSize: 11, color: Theme.of(context).hintColor),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _copyLink(url, label),
            child: const Text('复制链接'),
          ),
        ],
      ),
    );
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
            Text('${_isIOS ? 'iOS 包' : '安装包'} $_sizeText',
                style: TextStyle(
                    fontSize: 12, color: Theme.of(context).hintColor)),
          ],
          if (_isIOS) ...[
            const SizedBox(height: 10),
            Text(
              _ipaPath == null
                  ? 'iOS 不允许 App 自动覆盖安装：点「下载 iOS 包」会在这里直接下好 ipa，\n'
                      '下完自动弹出分享面板，存到「文件」或发给重签工具（手机上的「全能签」/ Sideloadly / 爱思）即可。'
                  : '已下载好，并在「文件」App → 我的 iPhone → 元音 里留有副本。\n'
                      '用「全能签」/ Sideloadly / 爱思 重签这个 ipa 后安装即可覆盖本机版本。',
              style:
                  TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
            ),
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
            SelectableText(_error!,
                style: TextStyle(
                    fontSize: 12, color: Theme.of(context).colorScheme.error)),
          ],
          if (_repoUrl.isNotEmpty) ...[
            const SizedBox(height: 8),
            _linkRow(context, '发布页', _repoUrl),
          ],
          if (_pkgUrl.isNotEmpty)
            _linkRow(context, _isIOS ? 'ipa 直链' : '安装包直链', _pkgUrl),
        ],
      ),
      actions: [
        TextButton(
          onPressed: (_downloading || _installing)
              ? null
              : () => Navigator.of(context).pop(),
          child: const Text('稍后'),
        ),
        if (_isIOS) ...[
          TextButton(
            onPressed: _downloading ? null : _openRepo,
            child: const Text('仓库页'),
          ),
          FilledButton(
            onPressed: _downloading || _installing
                ? null
                : (_ipaPath == null ? _startIosDownload : _shareIpa),
            child: Text(_downloading
                ? '下载 ${(_progress * 100).toStringAsFixed(0)}%'
                : _ipaPath == null
                    ? '下载 iOS 包'
                    : '导出 / 分享 ipa'),
          ),
        ] else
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
