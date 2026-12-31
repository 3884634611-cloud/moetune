import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/song.dart';
import '../net/kugou_playlists.dart';
import '../net/prefs.dart';

/// 歌单：本机持久化 + 云端自建歌单双向同步。曲目去重键与 [PlayerStore] 一致，
/// 优先用酷狗 hash，缺失时回退歌曲 id。
///
/// [cloudListid] 为空表示尚未上云；非空表示已绑定云端歌单，新建/加歌/删歌会异步写回云端。
class LocalPlaylist {
  final String id;
  final String name;
  final List<Song> songs;
  final String cloudListid;
  final String cloudGid;
  final int cloudType;
  final String cloudCover;
  final int cloudCount;

  const LocalPlaylist({
    required this.id,
    required this.name,
    required this.songs,
    this.cloudListid = '',
    this.cloudGid = '',
    this.cloudType = 0,
    this.cloudCover = '',
    this.cloudCount = 0,
  });

  /// 是否已绑定云端歌单。
  bool get isCloud => cloudListid.isNotEmpty;

  String get cover => songs.isEmpty ? cloudCover : songs.first.picURL;

  LocalPlaylist copyWith({
    String? name,
    List<Song>? songs,
    String? cloudListid,
    String? cloudGid,
    int? cloudType,
    String? cloudCover,
    int? cloudCount,
  }) =>
      LocalPlaylist(
        id: id,
        name: name ?? this.name,
        songs: songs ?? this.songs,
        cloudListid: cloudListid ?? this.cloudListid,
        cloudGid: cloudGid ?? this.cloudGid,
        cloudType: cloudType ?? this.cloudType,
        cloudCover: cloudCover ?? this.cloudCover,
        cloudCount: cloudCount ?? this.cloudCount,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'songs': songs.map((s) => s.toJson()).toList(),
        'cloudListid': cloudListid,
        'cloudGid': cloudGid,
        'cloudType': cloudType,
        'cloudCover': cloudCover,
        'cloudCount': cloudCount,
      };

  factory LocalPlaylist.fromJson(Map<String, dynamic> j) => LocalPlaylist(
        id: (j['id'] as String?) ?? '',
        name: (j['name'] as String?) ?? '未命名歌单',
        songs: (j['songs'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(Song.fromJson)
            .toList(),
        cloudListid: (j['cloudListid'] as String?) ?? '',
        cloudGid: (j['cloudGid'] as String?) ?? '',
        cloudType: (j['cloudType'] as num?)?.toInt() ?? 0,
        cloudCover: (j['cloudCover'] as String?) ?? '',
        cloudCount: (j['cloudCount'] as num?)?.toInt() ?? 0,
      );
}

/// 歌单管理器：新建 / 删除 / 重命名 / 加歌 / 移歌，持久化到 Prefs；
/// 登录后从云端拉取自建歌单并做双向同步，写云端失败静默保留本地。
class PlaylistStore extends ChangeNotifier {
  final List<LocalPlaylist> playlists = [];
  static const _kKey = 'localPlaylists';
  bool _cloudLoaded = false;

  /// 本地→云端补传状态，账号卡片小字展示，替代原来的静默失败。
  String syncStatus = '';

  bool _pushing = false;
  DateTime _lastCloudTry = DateTime.fromMillisecondsSinceEpoch(0);

  PlaylistStore() {
    _restore();
  }

  bool get cloudLoaded => _cloudLoaded;

  /// 退出登录时重置云端拉取标记，下次登录重新同步；本地缓存歌单保留为离线可见。
  void resetCloudSync() {
    _cloudLoaded = false;
    _lastCloudTry = DateTime.fromMillisecondsSinceEpoch(0);
    syncStatus = '';
  }

  String _key(Song song) => song.isNetease
      ? 'netease:${song.neteaseId > 0 ? song.neteaseId : song.id}'
      : ((song.kugouHash?.toLowerCase().isNotEmpty ?? false)
          ? song.kugouHash!.toLowerCase()
          : song.id.toString());

  LocalPlaylist? byId(String id) {
    for (final p in playlists) {
      if (p.id == id) return p;
    }
    return null;
  }

  LocalPlaylist? byCloudListid(String listid) {
    for (final p in playlists) {
      if (p.cloudListid == listid) return p;
    }
    return null;
  }

  bool contains(String plId, Song song) {
    final pl = byId(plId);
    if (pl == null) return false;
    final k = _key(song);
    return pl.songs.any((s) => _key(s) == k);
  }

  /// 登录后拉取云端自建歌单，按 cloudListid 合并进本地；曲目详情页按需拉取。
  /// 合并完再把「本地还没上云」的歌单补建到云端、把本地曲目补传上去。
  Future<void> syncFromCloud({bool force = false}) async {
    if (_cloudLoaded && !force) return;
    if (!KugouPlaylists.loggedIn()) return;
    // 拉取失败时页面重建会反复触发，加 30 秒冷却避免请求风暴被风控。
    final now = DateTime.now();
    if (!force && now.difference(_lastCloudTry).inSeconds < 30) return;
    _lastCloudTry = now;

    final lists = await KugouPlaylists.fetchLists();
    if (lists == null) {
      syncStatus = '云端歌单拉取失败 · ${KugouPlaylists.note}';
      notifyListeners();
      return;
    }
    _cloudLoaded = true;

    for (final cl in lists) {
      final lid = cl.id.toString();
      final existing = byCloudListid(lid);
      if (existing != null) {
        final idx = playlists.indexWhere((p) => p.id == existing.id);
        playlists[idx] = existing.copyWith(
          name: cl.name,
          cloudGid: cl.gid,
          cloudCover: cl.cover,
          cloudCount: cl.count,
        );
        continue;
      }
      // 本地同名且尚未上云的歌单直接绑定到这条云端歌单，避免同名字出现两份。
      final localIdx = playlists.indexWhere(
          (p) => p.cloudListid.isEmpty && p.name.trim() == cl.name.trim());
      if (localIdx >= 0) {
        final p = playlists[localIdx];
        playlists[localIdx] = p.copyWith(
          cloudListid: lid,
          cloudGid: cl.gid,
          cloudCover: cl.cover,
          cloudCount: cl.count,
        );
        continue;
      }
      playlists.insert(
        0,
        LocalPlaylist(
          id: 'cloud_${cl.id}',
          name: cl.name,
          songs: [],
          cloudListid: lid,
          cloudGid: cl.gid,
          cloudType: 0,
          cloudCover: cl.cover,
          cloudCount: cl.count,
        ),
      );
    }
    _persist();
    notifyListeners();

    await _pushLocalToCloud();
  }

  /// 把本地还没绑定云端的歌单补建到酷狗，并把歌单里的曲目补传上去。
  /// 已有云端歌单里的本地新增曲目也会顺带补传，保证「本地添加的」最终能进酷狗。
  Future<void> _pushLocalToCloud() async {
    if (_pushing || !KugouPlaylists.loggedIn()) return;
    _pushing = true;
    var created = 0;
    var createdFailed = 0;
    var uploaded = 0;
    var skipped = 0;
    try {
      final targets = playlists.where((p) => p.cloudListid.isEmpty).toList();
      for (final pl in targets) {
        final pair = await KugouPlaylists.createList(pl.name);
        final lid = pair.$1;
        if (lid.isEmpty) {
          createdFailed++;
          continue;
        }
        final idx = playlists.indexWhere((p) => p.id == pl.id);
        if (idx < 0) continue;
        playlists[idx] = playlists[idx]
            .copyWith(cloudListid: lid, cloudGid: pair.$2, cloudCount: pl.songs.length);
        _persist();
        notifyListeners();
        created++;
        for (final s in pl.songs.take(300)) {
          var ok = false;
          await KugouPlaylists.addSong(lid, s, (v) => ok = v);
          if (ok) {
            uploaded++;
          } else {
            skipped++;
          }
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }
      }
      // 已绑定云端歌单里「本地有、云端没有」的曲目在详情页拉到云端曲目时精确补传，
      // 那里能拿到云端现有的 hash 集合，不会重复写云端。
    } finally {
      _pushing = false;
      final cloudCount = playlists.where((p) => p.isCloud).length;
      final parts = <String>[
        '云端歌单 $cloudCount 个',
        if (created > 0) '本地歌单已上传 $created 个',
        if (uploaded > 0) '补传 $uploaded 首',
        if (skipped > 0) '$skipped 首未上云（非酷狗曲目或写失败）',
        if (createdFailed > 0) '$createdFailed 个新建失败',
      ];
      syncStatus = parts.join(' · ');
      _persist();
      notifyListeners();
    }
  }

  /// 新建歌单，返回新歌单 id；名称为空时给默认名。本地先落，登录后异步上云拿 listid。
  String create(String name) {
    final trimmed = name.trim();
    final finalName = trimmed.isEmpty ? '未命名歌单' : trimmed;
    final id = 'pl_${DateTime.now().millisecondsSinceEpoch}_${playlists.length}';
    playlists.insert(0, LocalPlaylist(id: id, name: finalName, songs: []));
    _persist();
    notifyListeners();

    if (KugouPlaylists.loggedIn()) {
      KugouPlaylists.createList(finalName).then((pair) {
        final listid = pair.$1;
        final gid = pair.$2;
        if (listid.isEmpty) return;
        final pl = byId(id);
        if (pl == null) return;
        final idx = playlists.indexWhere((p) => p.id == id);
        playlists[idx] = pl.copyWith(cloudListid: listid, cloudGid: gid);
        // listid 回写后，把本地已有曲目（如新建时带入的第一首）补传云端。
        for (final s in pl.songs) {
          KugouPlaylists.addSong(listid, s, (_) {});
        }
        _persist();
        notifyListeners();
      });
    }
    return id;
  }

  void delete(String id) {
    playlists.removeWhere((p) => p.id == id);
    _persist();
    notifyListeners();
  }

  void rename(String id, String name) {
    final pl = byId(id);
    if (pl == null) return;
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final idx = playlists.indexWhere((p) => p.id == id);
    playlists[idx] = pl.copyWith(name: trimmed);
    _persist();
    notifyListeners();
  }

  /// 加入歌曲；已存在则不重复添加。返回加入后是否在歌单内。本地先落，云端异步加歌。
  bool addSong(String plId, Song song) {
    final pl = byId(plId);
    if (pl == null) return false;
    final k = _key(song);
    if (pl.songs.any((s) => _key(s) == k)) return true;
    final idx = playlists.indexWhere((p) => p.id == plId);
    playlists[idx] = pl.copyWith(songs: [song, ...pl.songs]);
    _persist();
    notifyListeners();

    if (pl.isCloud) {
      KugouPlaylists.addSong(pl.cloudListid, song, (_) {});
    }
    return true;
  }

  void removeSong(String plId, Song song) {
    final pl = byId(plId);
    if (pl == null) return;
    final k = _key(song);
    final songs = pl.songs.where((s) => _key(s) != k).toList();
    final idx = playlists.indexWhere((p) => p.id == plId);
    playlists[idx] = pl.copyWith(songs: songs);
    _persist();
    notifyListeners();

    if (pl.isCloud) {
      KugouPlaylists.removeSong(pl.cloudListid, song, (_) {});
    }
  }

  /// 切换加入 / 移出；返回操作后歌曲是否在歌单内。
  bool toggleSong(String plId, Song song) {
    if (contains(plId, song)) {
      removeSong(plId, song);
      return false;
    }
    addSong(plId, song);
    return true;
  }

  /// 详情页拉到云端曲目后回填：按 hash/id 去重合并，云端曲目优先。
  /// 合并后把「只在本地有」的曲目补传上云，这也是登录前加到歌单里的歌最终进酷狗的路径。
  void attachTracks(String plId, List<Song> tracks) {
    final pl = byId(plId);
    if (pl == null) return;
    final cloudKeys = <String>{for (final s in tracks) _key(s)};
    final merged = <Song>[];
    final keys = <String>{};
    for (final s in [...tracks, ...pl.songs]) {
      if (keys.add(_key(s))) merged.add(s);
    }
    final idx = playlists.indexWhere((p) => p.id == plId);
    playlists[idx] = pl.copyWith(songs: merged, cloudCount: merged.length);
    _persist();
    notifyListeners();

    if (!pl.isCloud || !KugouPlaylists.loggedIn()) return;
    final localOnly =
        merged.where((s) => !cloudKeys.contains(_key(s))).take(100).toList();
    for (var i = 0; i < localOnly.length; i++) {
      final s = localOnly[i];
      Future<void>.delayed(Duration(milliseconds: 400 * (i + 1)), () {
        KugouPlaylists.addSong(pl.cloudListid, s, (_) {});
      });
    }
  }

  /// 「我喜欢」与收藏列表共用同一份云端曲目：整体替换，保证两处数量与内容一致。
  void setLikeSongs(List<Song> tracks) {
    final idx = playlists.indexWhere(
        (p) => p.name == '我喜欢' && p.cloudListid.isNotEmpty);
    if (idx < 0) return;
    playlists[idx] =
        playlists[idx].copyWith(songs: tracks, cloudCount: tracks.length);
    _persist();
    notifyListeners();
  }

  /// 点爱心后即时镜像进「我喜欢」歌单（云端写入由 PlayerStore 另外触发）。
  void mirrorLikeSong(Song song, {required bool added}) {
    final idx = playlists.indexWhere(
        (p) => p.name == '我喜欢' && p.cloudListid.isNotEmpty);
    if (idx < 0) return;
    final pl = playlists[idx];
    // 只知云端数量、曲目未拉取时，仅调整计数，避免列表凭空出现孤零零一首。
    if (pl.songs.isEmpty && pl.cloudCount > 0) {
      final c = added ? pl.cloudCount + 1 : pl.cloudCount - 1;
      playlists[idx] = pl.copyWith(cloudCount: c < 0 ? 0 : c);
      _persist();
      notifyListeners();
      return;
    }
    final k = _key(song);
    final has = pl.songs.any((s) => _key(s) == k);
    if (added == has) return;
    final next = added
        ? <Song>[song, ...pl.songs]
        : pl.songs.where((s) => _key(s) != k).toList();
    playlists[idx] = pl.copyWith(songs: next, cloudCount: next.length);
    _persist();
    notifyListeners();
  }

  // MARK: - 持久化

  void _restore() {
    final raw = Prefs.getString(_kKey);
    if (raw.isEmpty) return;
    try {
      final arr = jsonDecode(raw) as List<dynamic>;
      playlists
        ..clear()
        ..addAll(arr
            .whereType<Map<String, dynamic>>()
            .map(LocalPlaylist.fromJson)
            .where((p) => p.id.isNotEmpty));
    } catch (_) {}
  }

  void _persist() {
    Prefs.putString(_kKey, jsonEncode(playlists.map((p) => p.toJson()).toList()));
  }
}
