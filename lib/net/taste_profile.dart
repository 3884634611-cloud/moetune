import 'dart:convert';

import '../models/song.dart';
import 'prefs.dart';

/// 本地口味画像：只统计这台机器上自己听过什么，不联网、不上报、不猜。
///
/// 数据全部来自本机行为：
/// - 每首歌的起播次数、最后一次播放时间
/// - 歌手的累计出现次数
///
/// 用来给「每日推荐」的候选池打分，把它按自己口味重排。
class TasteProfile {
  static const String _kPlays = 'taste.plays';
  static const String _kLast = 'taste.last';
  static const String _kArtist = 'taste.artist';

  /// 最多记这么多首歌 / 个歌手，超了按时间淘汰最老的。
  static const int _maxSongs = 500;
  static const int _maxArtists = 200;

  static Map<String, int> _plays = <String, int>{};
  static Map<String, int> _last = <String, int>{};
  static Map<String, int> _artists = <String, int>{};
  static int _maxArtist = 1;
  static bool _ready = false;

  /// 一首歌的稳定主键：优先用酷狗 hash，本地歌用 id。
  static String keyOf(Song s) {
    final h = s.kugouHash;
    if (h != null && h.isNotEmpty) return h;
    return 'id:${s.id}';
  }

  static void _ensure() {
    if (_ready) return;
    _ready = true;
    _plays = _decode(_kPlays);
    _last = _decode(_kLast);
    _artists = _decode(_kArtist);
    _maxArtist = _artists.values.isEmpty
        ? 1
        : _artists.values.fold<int>(1, (a, b) => b > a ? b : a);
  }

  static Map<String, int> _decode(String key) {
    final raw = Prefs.getString(key);
    if (raw.isEmpty) return <String, int>{};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(k, v is int ? v : int.tryParse('$v') ?? 0));
    } catch (_) {
      return <String, int>{};
    }
  }

  /// 记录一次真实起播。调用方不必 await。
  static Future<void> record(Song song) async {
    _ensure();
    final k = keyOf(song);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _plays[k] = (_plays[k] ?? 0) + 1;
    _last[k] = now;
    final a = song.artist.trim();
    if (a.isNotEmpty && a != '未知歌手') {
      _artists[a] = (_artists[a] ?? 0) + 1;
      if (_artists[a]! > _maxArtist) _maxArtist = _artists[a]!;
    }
    _trim();
    await _persist();
  }

  static Future<void> _persist() async {
    await Prefs.putString(_kPlays, jsonEncode(_plays));
    await Prefs.putString(_kLast, jsonEncode(_last));
    await Prefs.putString(_kArtist, jsonEncode(_artists));
  }

  /// 超上限时按最后一次播放时间淘汰最老的。
  static void _trim() {
    if (_plays.length > _maxSongs) {
      final keys = _plays.keys.toList()
        ..sort((a, b) => (_last[a] ?? 0).compareTo(_last[b] ?? 0));
      final drop = keys.take(keys.length - (_maxSongs ~/ 2)).toList();
      for (final k in drop) {
        _plays.remove(k);
        _last.remove(k);
      }
    }
    if (_artists.length > _maxArtists) {
      final keys = _artists.keys.toList()
        ..sort((a, b) => (_artists[a] ?? 0).compareTo(_artists[b] ?? 0));
      final drop = keys.take(keys.length - (_maxArtists ~/ 2)).toList();
      for (final k in drop) {
        _artists.remove(k);
      }
      _maxArtist = _artists.values.isEmpty
          ? 1
          : _artists.values.fold<int>(1, (a, b) => b > a ? b : a);
    }
  }

  /// 歌手亲和度 0..1。没听过的给 0.35 基线，避免新歌手被一刀切。
  static double artistAffinity(String artist) {
    _ensure();
    final a = artist.trim();
    if (a.isEmpty || a == '未知歌手') return 0.35;
    final count = _artists[a] ?? 0;
    if (count <= 0) return 0.35;
    final norm = count / _maxArtist;
    return 0.35 + 0.65 * (norm > 1 ? 1 : norm);
  }

  /// 新鲜度 0..1：没听过最高，最近听过压到最低。
  static double novelty(String key, int nowSec) {
    _ensure();
    final last = _last[key];
    if (last == null || last <= 0) return 1.0;
    final days = (nowSec - last) / 86400.0;
    if (days < 1) return 0.12;
    if (days < 7) return 0.26;
    if (days < 30) return 0.52;
    if (days < 90) return 0.78;
    return 0.88;
  }

  /// 同名同键在当天内保持稳定，隔天变化，避免每次进页面顺序乱跳。
  static double _jitter(String key, int daySeed) {
    final h = key.hashCode ^ daySeed;
    return ((h.abs() % 1000) / 1000.0);
  }

  /// 给候选池打分排序。bias 是来源权重（0..1），来自调用方。
  static List<Song> rank(List<Song> candidates, {Map<String, double> bias = const {}}) {
    _ensure();
    final now = DateTime.now();
    final nowSec = now.millisecondsSinceEpoch ~/ 1000;
    final daySeed = now.year * 10000 + now.month * 100 + now.day;

    final scored = <(Song, double)>[];
    for (final s in candidates) {
      final k = keyOf(s);
      final a = artistAffinity(s.artist);
      final n = novelty(k, nowSec);
      final b = bias[k] ?? 0.0;
      final j = _jitter(k, daySeed);
      scored.add((s, 0.45 * a + 0.30 * n + 0.15 * b + 0.10 * j));
    }
    scored.sort((x, y) => y.$2.compareTo(x.$2));
    return scored.map((e) => e.$1).toList();
  }
}
