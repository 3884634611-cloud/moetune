import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../player/download_store.dart';
import '../theme/app_theme.dart';
import '../util/storage_volumes.dart';

/// 下载目录管理：保存多个候选目录并切换当前下载目录（支持 U 盘 / SD 卡）。
class DownloadDirsPage extends StatefulWidget {
  const DownloadDirsPage({super.key});

  @override
  State<DownloadDirsPage> createState() => _DownloadDirsPageState();
}

class _DownloadDirsPageState extends State<DownloadDirsPage>
    with WidgetsBindingObserver {
  List<StorageVolume> _volumes = [];
  bool _loading = true;
  bool _granted = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _refresh();
  }

  Future<void> _refresh() async {
    var granted = true;
    if (Platform.isAndroid) {
      final st = await Permission.manageExternalStorage.status;
      granted = st.isGranted;
    }
    final vols = await StorageVolumes.list();
    if (!mounted) return;
    setState(() {
      _granted = granted;
      _volumes = vols;
      _loading = false;
    });
  }

  Future<void> _requestPermission() async {
    if (!Platform.isAndroid) return;
    final st = await Permission.manageExternalStorage.request();
    if (!mounted) return;
    if (!st.isGranted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('需要「所有文件访问」权限才能写入 U 盘；请在系统设置中允许本应用'),
          duration: Duration(seconds: 4),
        ),
      );
    }
    await _refresh();
  }

  Future<void> _browse({String? startPath}) async {
    final picked = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => DirBrowserPage(initialPath: startPath)),
    );
    if (picked == null || !mounted) return;
    context.read<DownloadStore>().addDir(picked);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已选择下载目录：$picked'), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.watch<DownloadStore>();
    final dirs = store.savedDirs;

    return Scaffold(
      backgroundColor: theme.bg,
      appBar: AppBar(
        backgroundColor: theme.bg,
        foregroundColor: theme.text,
        elevation: 0,
        title: const Text('下载目录', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              _card(
                theme,
                title: '当前下载目录',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      store.usingDefaultDir ? '应用内目录（默认）' : '自定义目录',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.primary),
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      store.currentDirPath,
                      style: TextStyle(fontSize: 11, color: theme.textMuted, height: 1.35),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '下载音质：${store.quality.title}（${store.quality.detail}）',
                      style: TextStyle(fontSize: 11, color: theme.textMuted),
                    ),
                  ],
                ),
              ),
              if (Platform.isAndroid && !_granted)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: theme.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('还没有「所有文件访问」权限',
                            style: TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600, color: theme.text)),
                        const SizedBox(height: 4),
                        Text(
                          '要浏览手机目录、插 U 盘直接下载到 U 盘，需要允许访问所有文件；也可以只使用应用内默认目录。',
                          style: TextStyle(fontSize: 11, color: theme.textMuted, height: 1.4),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            _smallButton(theme, '去授权', _requestPermission),
                            const SizedBox(width: 8),
                            _smallButton(theme, '系统设置', () => openAppSettings()),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              _sectionTitle(theme, '候选目录（点一下即切换）'),
              _dirTile(
                theme,
                selected: store.usingDefaultDir,
                title: '应用内目录（默认）',
                subtitle: store.defaultDirPath,
                icon: Icons.phone_android,
                onTap: () => store.selectDir(store.defaultDirPath),
              ),
              for (final d in dirs)
                _dirTile(
                  theme,
                  selected: store.activeDirPath == d,
                  title: d.startsWith('/storage/') && _isRemovablePath(d) ? '自定义目录（U 盘 / 外接）' : '自定义目录',
                  subtitle: d,
                  icon: _isRemovablePath(d) ? Icons.usb : Icons.folder,
                  onTap: () => store.selectDir(d),
                  onRemove: () => store.removeSavedDir(d),
                ),
              const SizedBox(height: 6),
              _smallButton(theme, '添加目录（浏览手机 / U 盘）', () => _browse()),
              const SizedBox(height: 18),
              _sectionTitle(theme, '检测到的存储设备'),
              if (_loading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: theme.primary),
                    ),
                  ),
                )
              else if (_volumes.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    Platform.isAndroid
                        ? '暂未检测到存储设备（插上 U 盘后下拉刷新）'
                        : '当前平台仅支持应用内目录',
                    style: TextStyle(fontSize: 12, color: theme.textMuted),
                  ),
                )
              else
                for (final v in _volumes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: theme.card,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: theme.border),
                      ),
                      child: Row(
                        children: [
                          Icon(v.removable ? Icons.usb : Icons.sd_storage,
                              size: 22, color: theme.primary),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        v.label,
                                        style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: theme.text),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: theme.primary.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        v.removable ? 'U盘/外接' : v.typeLabel,
                                        style: TextStyle(fontSize: 9, color: theme.primary),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(v.path,
                                    style: TextStyle(fontSize: 10, color: theme.textMuted),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () => store.selectDir(v.path),
                            child: Text('用根目录', style: TextStyle(fontSize: 11, color: theme.primary)),
                          ),
                          TextButton(
                            onPressed: () => _browse(startPath: v.path),
                            child: Text('浏览', style: TextStyle(fontSize: 11, color: theme.primary)),
                          ),
                        ],
                      ),
                    ),
                  ),
              const SizedBox(height: 10),
              Text(
                '提示：下载到 U 盘前请先插好 U 盘并确认已挂载；下载完成后可在文件管理里看到对应音频文件。',
                style: TextStyle(fontSize: 11, color: theme.textFaint, height: 1.45),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _isRemovablePath(String path) {
    for (final v in _volumes) {
      if (v.removable && path == v.path) return true;
      if (v.removable && path.startsWith('${v.path}/')) return true;
    }
    return false;
  }

  Widget _sectionTitle(AppTheme theme, String text) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text(text,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: theme.text)),
      );

  Widget _card(AppTheme theme, {required String title, required Widget child}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(fontSize: 12, color: theme.textMuted)),
            const SizedBox(height: 6),
            child,
          ],
        ),
      );

  Widget _smallButton(AppTheme theme, String label, VoidCallback onTap) => Align(
        alignment: Alignment.centerLeft,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: theme.primary,
              borderRadius: BorderRadius.circular(50),
            ),
            child: Text(label,
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
          ),
        ),
      );

  Widget _dirTile(
    AppTheme theme, {
    required bool selected,
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
    VoidCallback? onRemove,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? theme.primary.withValues(alpha: 0.10) : theme.card,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? theme.primary : theme.border),
            ),
            child: Row(
              children: [
                Icon(icon, size: 20, color: selected ? theme.primary : theme.textMuted),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: selected ? theme.primary : theme.text)),
                      const SizedBox(height: 2),
                      Text(subtitle,
                          style: TextStyle(fontSize: 10, color: theme.textMuted),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
                if (selected)
                  Icon(Icons.check_circle, size: 18, color: theme.primary),
                if (onRemove != null)
                  IconButton(
                    tooltip: '移除',
                    onPressed: onRemove,
                    icon: Icon(Icons.close, size: 18, color: theme.textFaint),
                  ),
              ],
            ),
          ),
        ),
      );
}

/// 目录浏览器：列出存储卷与子目录，支持新建文件夹并选择当前目录。
class DirBrowserPage extends StatefulWidget {
  final String? initialPath;
  const DirBrowserPage({super.key, this.initialPath});

  @override
  State<DirBrowserPage> createState() => _DirBrowserPageState();
}

class _DirBrowserPageState extends State<DirBrowserPage>
    with WidgetsBindingObserver {
  List<StorageVolume> _volumes = [];
  String _current = '';
  List<Directory> _dirs = [];
  String _error = '';
  bool _granted = true;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _bootstrap(keepPath: true);
  }

  Future<void> _bootstrap({bool keepPath = false}) async {
    var granted = true;
    if (Platform.isAndroid) {
      var st = await Permission.manageExternalStorage.status;
      if (!st.isGranted && !keepPath) {
        st = await Permission.manageExternalStorage.request();
      }
      granted = st.isGranted;
    }
    final vols = await StorageVolumes.list();
    if (!mounted) return;
    setState(() {
      _granted = granted;
      _volumes = vols;
    });
    String target;
    if (keepPath && _current.isNotEmpty) {
      target = _current;
    } else if (widget.initialPath != null && widget.initialPath!.isNotEmpty) {
      target = widget.initialPath!;
    } else if (vols.isNotEmpty) {
      target = vols.first.path;
    } else {
      final store = context.read<DownloadStore>();
      target = store.currentDirPath.isNotEmpty ? store.currentDirPath : store.defaultDirPath;
    }
    _enter(target);
  }

  void _enter(String path) {
    final normalized = path.length > 1 && path.endsWith('/')
        ? path.substring(0, path.length - 1)
        : path;
    final list = <Directory>[];
    var err = '';
    try {
      final d = Directory(normalized);
      if (!d.existsSync()) {
        err = '目录不存在';
      } else {
        for (final e in d.listSync(followLinks: false)) {
          if (e is! Directory) continue;
          final name = e.path.split('/').last;
          if (name.startsWith('.')) continue;
          list.add(e);
        }
        list.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
      }
    } catch (e) {
      err = '无法读取该目录：$e';
    }
    if (!mounted) return;
    setState(() {
      _current = normalized;
      _dirs = list;
      _error = err;
      _loading = false;
    });
  }

  String? _parentPath() {
    if (_current.isEmpty) return null;
    for (final v in _volumes) {
      if (_current == v.path) return null;
    }
    final parent = Directory(_current).parent.path;
    if (parent == _current) return null;
    // 不越过 /storage、/ 等系统目录
    if (parent == '/storage' || parent == '/' || parent == '/mnt' || parent == '/storage/emulated') {
      return null;
    }
    return parent;
  }

  Future<void> _createFolder() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建文件夹'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '文件夹名称'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    if (name.contains('/') || name.contains('\\')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('文件夹名称不能包含斜杠')),
      );
      return;
    }
    try {
      final d = Directory('$_current/$name')..createSync(recursive: true);
      _enter(d.path);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('创建失败：$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final parent = _parentPath();
    final surfacePaths = <String>[
      if (_volumes.isNotEmpty) ..._volumes.map((v) => v.path),
    ];

    return Scaffold(
      backgroundColor: theme.bg,
      appBar: AppBar(
        backgroundColor: theme.bg,
        foregroundColor: theme.text,
        elevation: 0,
        title: const Text('选择文件夹', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Center(
              child: GestureDetector(
                onTap: _current.isEmpty ? null : () => Navigator.of(context).pop(_current),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    color: theme.primary,
                    borderRadius: BorderRadius.circular(50),
                  ),
                  child: const Text('选择当前目录',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (Platform.isAndroid && !_granted)
              Container(
                margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.card,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: theme.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '未获得「所有文件访问」权限，可能无法浏览/写入 U 盘',
                        style: TextStyle(fontSize: 11, color: theme.textMuted),
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        await Permission.manageExternalStorage.request();
                        if (mounted) _bootstrap(keepPath: false);
                      },
                      child: Text('去授权', style: TextStyle(fontSize: 12, color: theme.primary)),
                    ),
                  ],
                ),
              ),
            if (surfacePaths.isNotEmpty)
              SizedBox(
                height: 42,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    for (final v in _volumes)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: GestureDetector(
                          onTap: () => _enter(v.path),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: _current == v.path || _current.startsWith('${v.path}/')
                                  ? theme.primary
                                  : theme.card,
                              borderRadius: BorderRadius.circular(50),
                              border: Border.all(
                                  color: _current == v.path || _current.startsWith('${v.path}/')
                                      ? theme.primary
                                      : theme.border),
                            ),
                            child: Row(
                              children: [
                                Icon(v.removable ? Icons.usb : Icons.smartphone,
                                    size: 14,
                                    color: _current == v.path || _current.startsWith('${v.path}/')
                                        ? Colors.white
                                        : theme.textMuted),
                                const SizedBox(width: 4),
                                Text(
                                  v.removable ? '${v.label}（U盘）' : v.label,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: _current == v.path || _current.startsWith('${v.path}/')
                                        ? Colors.white
                                        : theme.text,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_current,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.text),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      _miniBtn(theme, Icons.arrow_upward, '上一级', parent == null ? null : () => _enter(parent)),
                      const SizedBox(width: 8),
                      _miniBtn(theme, Icons.create_new_folder, '新建文件夹', _createFolder),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error.isNotEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_error,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 12, color: theme.textMuted)),
                                const SizedBox(height: 10),
                                TextButton(
                                  onPressed: () => _bootstrap(keepPath: false),
                                  child: Text('重试', style: TextStyle(color: theme.primary)),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _dirs.isEmpty
                          ? Center(
                              child: Text('这个目录没有子文件夹，可直接点右上角「选择当前目录」',
                                  style: TextStyle(fontSize: 12, color: theme.textMuted)),
                            )
                          : ListView.builder(
                              itemCount: _dirs.length,
                              itemBuilder: (ctx, i) {
                                final d = _dirs[i];
                                final name = d.path.split('/').last;
                                return ListTile(
                                  dense: true,
                                  leading: Icon(Icons.folder, color: theme.primary, size: 24),
                                  title: Text(name,
                                      style: TextStyle(fontSize: 14, color: theme.text),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis),
                                  trailing: Icon(Icons.chevron_right, color: theme.textFaint),
                                  onTap: () => _enter(d.path),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniBtn(AppTheme theme, IconData icon, String label, VoidCallback? onTap) {
    final enabled = onTap != null;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: theme.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: theme.border),
        ),
        child: Row(
          children: [
            Icon(icon, size: 14, color: enabled ? theme.primary : theme.textFaint),
            const SizedBox(width: 4),
            Text(label,
                style: TextStyle(
                    fontSize: 11,
                    color: enabled ? theme.text : theme.textFaint,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}
