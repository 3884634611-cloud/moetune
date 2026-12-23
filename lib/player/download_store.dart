import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/audio_quality.dart';
import '../models/song.dart';
import '../net/http_client.dart';
import '../net/kugou_api.dart';
import '../net/kugou_signed.dart';
import '../net/netease_api.dart';
import '../net/netease_auth.dart';
import '../net/prefs.dart';
import '../util/background_keepalive.dart';

/// 已下载条目，对齐安卓 `download/DownloadManager.kt#DownloadedItem`。
class DownloadedItem {
  final Song song;
  final String fileName;

  /// 完整落盘路径（选择自定义目录 / U 盘时记录实际位置；旧条目为空则落到默认目录）。
  final String filePath;
  final int bytes;
  final int date;
  final String? format;
  final int? kbps;
  final List<LyricLine> lyric;

  const DownloadedItem({
    required this.song,
    required this.fileName,
    required this.bytes,
    required this.date,
    required this.format,
    required this.kbps,
    this.filePath = '',
    this.lyric = const [],
  });

  String get sizeText => '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  String get detailText {
    final parts = <String>[];
    if (format != null && format!.isNotEmpty) parts.add(format!);
    if (kbps != null && kbps! > 0) parts.add('${kbps}kbps');
    parts.add(sizeText);
    return parts.join(' · ');
  }

  Map<String, dynamic> toJson() => {
        'song': song.toJson(),
        'fileName': fileName,
        'filePath': filePath,
        'bytes': bytes,
        'date': date,
        'format': format,
        'kbps': kbps,
        'lyric': lyric.map((e) => e.toJson()).toList(),
      };

  factory DownloadedItem.fromJson(Map<String, dynamic> j) => DownloadedItem(
        song: Song.fromJson((j['song'] as Map<String, dynamic>?) ?? const {}),
        fileName: (j['fileName'] as String?) ?? '',
        filePath: (j['filePath'] as String?) ?? '',
        bytes: (j['bytes'] as num?)?.toInt() ?? 0,
        date: (j['date'] as num?)?.toInt() ?? 0,
        format: j['format'] as String?,
        kbps: (j['kbps'] as num?)?.toInt(),
        lyric: ((j['lyric'] as List<dynamic>?) ?? [])
            .whereType<Map<String, dynamic>>()
            .map(LyricLine.fromJson)
            .toList(),
      );
}

/// 本地下载管理器：取址 → 落盘 → 文件头辨格式 → 进度/持久化，对齐安卓 DownloadManager。
class DownloadStore extends ChangeNotifier {
  static const String _kDir = 'download.activeDir';
  static const String _kDirs = 'download.savedDirs';
  static const String _kQuality = 'download.quality';

  final List<DownloadedItem> items = [];
  final Map<int, double> progress = {};
  final List<int> activeIds = [];
  String? lastMessage;
  AudioQuality quality = AudioQuality.flac;

  // 批量下载（整单顺序下载，可随时取消剩余）
  final List<Song> _batchQueue = [];
  bool _batchLoopActive = false;
  bool batchRunning = false;
  int batchTotal = 0;
  int batchDone = 0;
  int batchFailed = 0;

  String get batchText => batchRunning ? '批量下载中 $batchDone/$batchTotal' : '';

  /// 把一组歌曲加入批量下载队列（自动跳过已下载/下载中的）。
  void downloadBatch(List<Song> songs) {
    final seen = <int>{};
    final todo = <Song>[];
    for (final s in songs) {
      if (!seen.add(s.id)) continue;
      if (isDownloaded(s) || activeIds.contains(s.id)) continue;
      if (_batchQueue.any((q) => q.id == s.id)) continue;
      todo.add(s);
    }
    if (todo.isEmpty) {
      lastMessage = '所选歌曲均已下载或已在队列中';
      notifyListeners();
      return;
    }
    if (!batchRunning) {
      batchTotal = 0;
      batchDone = 0;
      batchFailed = 0;
    }
    _batchQueue.addAll(todo);
    batchTotal += todo.length;
    batchRunning = true;
    lastMessage = '已加入批量下载：${todo.length} 首（共 $batchTotal 首）';
    notifyListeners();
    _runBatch();
  }

  /// 取消队列里还没开始的歌曲，正在下载的那一首会下完。
  void cancelBatch() {
    if (!batchRunning && _batchQueue.isEmpty) return;
    _batchQueue.clear();
    batchRunning = false;
    lastMessage = '已取消剩余批量下载（完成 $batchDone/$batchTotal）';
    _syncKeepAlive();
    notifyListeners();
  }

  // MARK: - 后台保活

  bool _keepAliveHeld = false;

  String _keepAliveText() {
    if (activeIds.length > 1) return '正在下载 ${activeIds.length} 首';
    final msg = lastMessage ?? '';
    return msg.isNotEmpty ? msg : '正在下载歌曲';
  }

  /// 下载 / 批量下载期间保持前台服务 + 唤醒锁，切后台或锁屏后不中断。
  void _syncKeepAlive() {
    final need = activeIds.isNotEmpty || batchRunning || _batchQueue.isNotEmpty;
    if (need) {
      final text = _keepAliveText();
      if (!_keepAliveHeld) {
        _keepAliveHeld = true;
        BackgroundKeepAlive.begin('元音正在后台下载', text: text);
      } else {
        BackgroundKeepAlive.update('元音正在后台下载', text: text);
      }
    } else if (_keepAliveHeld) {
      _keepAliveHeld = false;
      BackgroundKeepAlive.end();
    }
  }

  Future<void> _runBatch() async {
    if (_batchLoopActive) return;
    _batchLoopActive = true;
    try {
      while (_batchQueue.isNotEmpty) {
        if (!batchRunning) break;
        final song = _batchQueue.removeAt(0);
        if (!isDownloaded(song) && !activeIds.contains(song.id)) {
          lastMessage = '批量下载中（${batchDone + 1}/$batchTotal）：${song.name}';
          notifyListeners();
          await download(song);
          if (isDownloaded(song)) {
            batchDone++;
          } else {
            batchFailed++;
          }
        } else {
          batchDone++;
        }
        notifyListeners();
      }
    } finally {
      _batchLoopActive = false;
      if (batchRunning) {
        batchRunning = false;
        final failTxt = batchFailed > 0 ? '，失败 $batchFailed 首' : '';
        lastMessage = '批量下载完成：成功 $batchDone/$batchTotal$failTxt';
        _syncKeepAlive();
        notifyListeners();
      }
    }
  }

  /// 应用内默认目录（下载记录 downloads.json 也放这里）。
  String defaultDirPath = '';

  /// 当前选中的下载目录；空串表示用应用内默认目录。
  String activeDirPath = '';

  /// 用户添加过的多个下载目录（不含默认目录）。
  List<String> savedDirs = [];

  Directory? _dir;
  File get _storeFile => File('${_dir?.path}/downloads.json');

  bool get usingDefaultDir => activeDirPath.isEmpty;
  String get currentDirPath => activeDirPath.isEmpty ? defaultDirPath : activeDirPath;

  Future<void> init() async {
    _dir = await getApplicationDocumentsDirectory();
    defaultDirPath = _dir?.path ?? '';
    activeDirPath = Prefs.getString(_kDir);
    try {
      final raw = jsonDecode(Prefs.getString(_kDirs));
      if (raw is List) {
        savedDirs = raw
            .whereType<String>()
            .where((e) => e.isNotEmpty && e != defaultDirPath)
            .toSet()
            .toList();
      }
    } catch (_) {
      savedDirs = [];
    }
    if (activeDirPath == defaultDirPath) activeDirPath = '';
    final qName = Prefs.getString(_kQuality);
    quality = AudioQuality.values.firstWhere(
      (e) => e.name == qName,
      orElse: () => AudioQuality.flac,
    );
    restoreLocal();
  }

  void setQuality(AudioQuality q) {
    if (quality == q) return;
    quality = q;
    Prefs.putString(_kQuality, q.name);
    notifyListeners();
  }

  void selectDir(String path) {
    final p = _normDir(path);
    final next = (p.isEmpty || p == defaultDirPath) ? '' : p;
    if (activeDirPath == next) return;
    activeDirPath = next;
    if (next.isNotEmpty && !savedDirs.contains(next)) {
      savedDirs.add(next);
      _persistDirs();
    }
    Prefs.putString(_kDir, activeDirPath);
    lastMessage = '下载目录已切换：${next.isEmpty ? '应用内目录（默认）' : next}';
    notifyListeners();
  }

  void addDir(String path) {
    final p = _normDir(path);
    if (p.isEmpty) return;
    if (p != defaultDirPath && !savedDirs.contains(p)) {
      savedDirs.add(p);
      _persistDirs();
    }
    selectDir(p);
  }

  void removeSavedDir(String path) {
    final p = _normDir(path);
    savedDirs.remove(p);
    _persistDirs();
    if (activeDirPath == p) {
      activeDirPath = '';
      Prefs.putString(_kDir, '');
    }
    notifyListeners();
  }

  static String _normDir(String raw) {
    var p = raw.trim();
    while (p.length > 1 && (p.endsWith('/') || p.endsWith('\\'))) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  void _persistDirs() {
    Prefs.putString(_kDirs, jsonEncode(savedDirs));
  }

  String _itemPath(DownloadedItem it) =>
      it.filePath.isNotEmpty ? it.filePath : '${defaultDirPath}/${it.fileName}';

  void _deleteItemFile(DownloadedItem it) {
    try {
      final f = File(_itemPath(it));
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  bool isDownloaded(Song song) => items.any((it) => it.song.id == song.id);
  bool isDownloading(Song song) => activeIds.contains(song.id);
  DownloadedItem? localItem(Song song) {
    for (final it in items) {
      if (it.song.id == song.id) return it;
    }
    return null;
  }

  /// 播放前校验本地文件：存在、大小达标、头部不是 HTML/JSON 错误页。返回本地路径。
  String? validatedLocal(Song song) {
    final item = localItem(song);
    if (item == null) return null;
    final f = File(_itemPath(item));
    if (!f.existsSync()) return null;
    final size = f.lengthSync();
    if (size <= 200000) {
      removeLocal(song);
      return null;
    }
    final head = _readHead(f, 4);
    final ascii = String.fromCharCodes(head);
    if (ascii.startsWith('<htm') ||
        ascii.startsWith('<!DO') ||
        ascii.startsWith('<?x') ||
        ascii.startsWith('{') ||
        ascii.startsWith('[')) {
      removeLocal(song);
      return null;
    }
    return f.path;
  }

  // MARK: - 下载

  Future<void> download(Song song) async {
    if (isDownloaded(song) || activeIds.contains(song.id)) return;
    final target = Directory(currentDirPath);
    try {
      if (!target.existsSync()) target.createSync(recursive: true);
      final probe = File('${target.path}/.moetune_write_test_${DateTime.now().microsecondsSinceEpoch}');
      probe.writeAsStringSync('ok');
      probe.deleteSync();
    } catch (_) {
      lastMessage = '下载目录不可写，请到音乐库→下载目录重新选择：${target.path}';
      notifyListeners();
      return;
    }
    activeIds.add(song.id);
    progress[song.id] = 0.0;
    lastMessage = '开始下载：${song.name}';
    _syncKeepAlive();
    notifyListeners();

    if (song.isNetease) {
      final r = await NeteaseAPI.bestURL(
        song,
        quality,
        cookie: NeteaseAuth.I.cookie,
      );
      final u = r.url;
      if (u == null) {
        _finishFailure(song, '网易云没有可用下载地址');
        return;
      }
      await _startTask(song, u);
      return;
    }

    final hash = song.kugouHash;
    if (hash == null || hash.isEmpty) {
      _finishFailure(song, '没有可用的下载地址');
      return;
    }

    final urlCompleter = Completer<String?>();
    KugouSigned.bestURL(
      hash,
      flacHash: song.kugouFlacHash,
      hiresHash: song.kugouHiresHash,
      target: quality,
      albumId: song.albumId ?? '',
      albumAudioId: song.albumAudioId,
      completion: (u, br, type) {
        if (!urlCompleter.isCompleted) urlCompleter.complete(u);
      },
    );
    String? url = await urlCompleter.future;
    if (url == null) {
      final info = await KugouAPI.playInfo(hash);
      url = info.$1;
    }
    if (url == null) {
      _finishFailure(song, '没有可用的下载地址');
      return;
    }
    await _startTask(song, url);
  }

  Future<void> _startTask(Song song, String url) async {
    final dir = Directory(currentDirPath);
    if (dir.path.isEmpty) return;
    final tmp = File('${dir.path}/${song.id}.tmp');
    if (_keepAliveHeld) {
      BackgroundKeepAlive.update('元音正在后台下载', text: '正在下载：${song.name}');
    }
    try {
      await Http.client.download(
        url,
        tmp.path,
        onReceiveProgress: (rec, total) {
          if (total > 0) {
            progress[song.id] = (rec / total).clamp(0.0, 1.0).toDouble();
            notifyListeners();
          }
        },
        options: Options(headers: const {
          'User-Agent':
              'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1',
        }),
      );

      final detected = _detectFormat(tmp);
      final destName = '${_safeBaseName(song)}.${detected.ext}';
      final dest = File('${dir.path}/$destName');
      if (dest.existsSync()) dest.deleteSync();
      tmp.renameSync(dest.path);

      final realSize = dest.lengthSync();
      if (realSize < 200000) {
        dest.deleteSync();
        _finishFailure(song, '文件异常（可能无版权），已丢弃');
        return;
      }
      final kbps = _estimateKbps(realSize, song.durationMs);
      final item = DownloadedItem(
        song: song,
        fileName: destName,
        filePath: dest.path,
        bytes: realSize,
        date: DateTime.now().millisecondsSinceEpoch,
        format: detected.label,
        kbps: kbps,
      );
      items.removeWhere((it) => it.song.id == song.id);
      items.insert(0, item);
      activeIds.remove(song.id);
      progress.remove(song.id);
      lastMessage = '下载完成：${song.name}';
      _syncKeepAlive();
      persistLocal();
      notifyListeners();
      _attachLyric(song);
    } catch (e) {
      if (tmp.existsSync()) tmp.deleteSync();
      _finishFailure(song, e.toString());
    }
  }

  // 下载联网期间顺手把歌词落盘，断网播放本地文件时可用。
  Future<void> _attachLyric(Song song) async {
    final List<LyricLine> lines;
    try {
      if (song.isNetease) {
        final id = song.neteaseId > 0 ? song.neteaseId : song.id;
        lines = await NeteaseAPI.lyric(id);
      } else {
        final hash = song.kugouHash;
        if (hash == null || hash.isEmpty) return;
        lines = await KugouAPI.lyric(hash, song.durationMs);
      }
    } catch (_) {
      return;
    }
    if (lines.isEmpty) return;
    final idx = items.indexWhere((it) => it.song.id == song.id);
    if (idx < 0) return;
    final old = items[idx];
    items[idx] = DownloadedItem(
      song: old.song,
      fileName: old.fileName,
      filePath: old.filePath,
      bytes: old.bytes,
      date: old.date,
      format: old.format,
      kbps: old.kbps,
      lyric: lines,
    );
    persistLocal();
    notifyListeners();
  }

  void _finishFailure(Song song, String message) {
    activeIds.remove(song.id);
    progress.remove(song.id);
    lastMessage = '下载失败：$message';
    _syncKeepAlive();
    notifyListeners();
  }

  void remove(DownloadedItem item) {
    _deleteItemFile(item);
    items.removeWhere((it) => it.song.id == item.song.id);
    lastMessage = '已删除：${item.song.name}';
    persistLocal();
    notifyListeners();
  }

  void removeLocal(Song song) {
    final item = localItem(song);
    if (item == null) return;
    _deleteItemFile(item);
    items.removeWhere((it) => it.song.id == song.id);
    persistLocal();
    notifyListeners();
  }

  // MARK: - 格式 / 文件名 / 持久化

  String _safeBaseName(Song song) {
    final raw = song.artist.isEmpty ? song.name : '${song.artist} - ${song.name}';
    final cleaned = raw.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
    return cleaned.length > 120 ? cleaned.substring(0, 120) : cleaned;
  }

  _Fmt _detectFormat(File f) {
    final head = _readHead(f, 16);
    final ascii = String.fromCharCodes(head.take(4));
    if (ascii.startsWith('fLaC')) return const _Fmt('flac', 'FLAC');
    if (ascii.startsWith('ftyp') ||
        (head.length >= 4 && String.fromCharCodes(head).contains('ftyp'))) {
      return const _Fmt('m4a', 'M4A');
    }
    if (ascii.startsWith('OggS')) return const _Fmt('ogg', 'OGG');
    if (head.length >= 2 &&
        (head[1] == 0xF1 || head[1] == 0xF9 || head[1] == 0xF8)) {
      return const _Fmt('aac', 'AAC');
    }
    return const _Fmt('mp3', 'MP3');
  }

  int _estimateKbps(int bytes, int durationMs) {
    if (durationMs <= 0) return 0;
    final seconds = durationMs / 1000.0;
    return ((bytes * 8 / 1000) / seconds).round();
  }

  List<int> _readHead(File f, int n) {
    final raf = f.openSync();
    final buf = Uint8List(n);
    final read = raf.readIntoSync(buf, 0, n);
    raf.closeSync();
    return buf.sublist(0, read < 0 ? 0 : read);
  }

  void restoreLocal() {
    if (!_storeFile.existsSync()) return;
    try {
      final arr = jsonDecode(_storeFile.readAsStringSync()) as List<dynamic>;
      items
        ..clear()
        ..addAll(arr
            .whereType<Map<String, dynamic>>()
            .map((j) => DownloadedItem.fromJson(j)));
    } catch (_) {}
  }

  void persistLocal() {
    final arr = items.map((it) => it.toJson()).toList();
    _storeFile.writeAsStringSync(jsonEncode(arr));
  }
}

class _Fmt {
  final String ext;
  final String label;
  const _Fmt(this.ext, this.label);
}
