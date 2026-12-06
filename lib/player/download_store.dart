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

/// 已下载条目，对齐安卓 `download/DownloadManager.kt#DownloadedItem`。
class DownloadedItem {
  final Song song;
  final String fileName;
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
        'bytes': bytes,
        'date': date,
        'format': format,
        'kbps': kbps,
        'lyric': lyric.map((e) => e.toJson()).toList(),
      };

  factory DownloadedItem.fromJson(Map<String, dynamic> j) => DownloadedItem(
        song: Song.fromJson((j['song'] as Map<String, dynamic>?) ?? const {}),
        fileName: (j['fileName'] as String?) ?? '',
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
  final List<DownloadedItem> items = [];
  final Map<int, double> progress = {};
  final List<int> activeIds = [];
  String? lastMessage;
  AudioQuality quality = AudioQuality.flac;

  Directory? _dir;
  File get _storeFile => File('${_dir?.path}/downloads.json');

  Future<void> init() async {
    _dir = await getApplicationDocumentsDirectory();
    restoreLocal();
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
    final f = File('${_dir?.path}/${item.fileName}');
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
    activeIds.add(song.id);
    progress[song.id] = 0.0;
    lastMessage = '开始下载：${song.name}';
    notifyListeners();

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
    final dir = _dir;
    if (dir == null) return;
    final tmp = File('${dir.path}/${song.id}.tmp');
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
    final hash = song.kugouHash;
    if (hash == null || hash.isEmpty) return;
    final List<LyricLine> lines;
    try {
      lines = await KugouAPI.lyric(hash, song.durationMs);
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
    notifyListeners();
  }

  void remove(DownloadedItem item) {
    final dir = _dir;
    if (dir != null) {
      final f = File('${dir.path}/${item.fileName}');
      if (f.existsSync()) f.deleteSync();
    }
    items.removeWhere((it) => it.song.id == item.song.id);
    lastMessage = '已删除：${item.song.name}';
    persistLocal();
    notifyListeners();
  }

  void removeLocal(Song song) {
    final item = localItem(song);
    if (item == null) return;
    final dir = _dir;
    if (dir != null) {
      final f = File('${dir.path}/${item.fileName}');
      if (f.existsSync()) f.deleteSync();
    }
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
