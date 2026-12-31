import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../models/song.dart';
import 'kugou_signed.dart';
import 'prefs.dart';

/// 云端收藏 / 听歌历史网关，对齐安卓 `net/KugouFavorites.kt`：
///  - 收藏歌单列表  POST /v7/get_all_list（cloudlist.service.kugou.com）
///  - 歌单曲目      GET  /pubsongs/v2/get_other_list_file_nofilt
///  - 加歌          POST /cloudlist.service/v6/add_song
///  - 删歌          POST /v4/delete_songs（按歌单内 fileid）
///  - 历史上报      POST /playhistory/v1/upload_songs
/// 未登录或云端不可用时静默失败，不影响本地收藏。
class KugouFavorites {
  KugouFavorites._();

  static const _kListId = 'favListId';
  static const _kGid = 'favGid';

  /// 最近一次云端同步的状态诊断，账号页小字展示。
  static String favNote = '';

  /// 登录态以 Prefs 中真实凭证为准（KugouSigned.token/userid 带取址种子兜底，不能用来判登录）。
  static bool loggedIn() =>
      Prefs.getString('kugouToken').isNotEmpty &&
      Prefs.getInt('kugouUserid') != 0;

  static String _listId() => Prefs.getString(_kListId);

  static void _note(String tag, Map<String, dynamic>? json) {
    final st = (json?['status'] as int?) ?? -1;
    final ec = (json?['error_code'] as int?) ?? 0;
    final head = KugouSigned.lastRaw.length > 260
        ? KugouSigned.lastRaw.substring(0, 260)
        : KugouSigned.lastRaw;
    favNote = '$tag status=$st code=$ec {$head}';
    debugPrint('KGFAV $tag status=$st code=$ec ${KugouSigned.lastRaw}');
  }

  // MARK: - 解析辅助

  static String _asString(Map<String, dynamic> m, String k) =>
      (m[k] as String?) ?? '';

  static int _asInt(Map<String, dynamic> m, String k) => _toInt(m[k]);

  static int _toInt(dynamic v) {
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static int _asLong(Map<String, dynamic> m, String k) => _toInt(m[k]);

  static int _longMulti(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = _asLong(m, k);
      if (v != 0) return v;
    }
    return 0;
  }

  static List<Map<String, dynamic>> _objList(
      Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is List) {
        final out = v
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (out.isNotEmpty) return out;
      } else if (v is Map) {
        final nested = _objList(Map<String, dynamic>.from(v), keys);
        if (nested.isNotEmpty) return nested;
      }
    }
    return const [];
  }

  static int _hashId(String hash) {
    if (hash.length < 7) return 0;
    final v = int.tryParse(hash.substring(0, 7), radix: 16) ?? 0;
    final bounded = v.abs().clamp(1, 1 << 30).toInt();
    return -bounded;
  }

  static String _picCover(String? s) =>
      (s == null || s.isEmpty) ? '' : s.replaceAll('{size}', '240');

  static Song? _parseSong(Map<String, dynamic> item) {
    final wrapped = item['song'];
    if (wrapped is Map) item = Map<String, dynamic>.from(wrapped);
    final hash = _asString(item, 'hash').toLowerCase();
    if (hash.isEmpty) return null;

    var artist = '';
    final singers = item['singerinfo'] as List?;
    if (singers != null) {
      artist = singers
          .whereType<Map<String, dynamic>>()
          .map((e) => _asString(e, 'name'))
          .join(' / ');
    }

    var name = _asString(item, 'name');
    if (name.isEmpty) name = _asString(item, 'songname');
    if (name.isEmpty) name = '未知歌曲';
    if (artist.isNotEmpty && name.startsWith('$artist - ')) {
      name = name.substring(artist.length + 3);
    }

    final albumInfo = item['albuminfo'] as Map<String, dynamic>?;
    final album = albumInfo != null
        ? _asString(albumInfo, 'name')
        : _asString(item, 'album_name');

    // 收藏/歌单曲目回包 timelen 已是毫秒，直接作为 durationMs，不再乘 1000。
    final dur = _asInt(item, 'timelen') > 0
        ? _asInt(item, 'timelen')
        : _asInt(item, 'duration');

    var pic = _picCover(_asString(item, 'cover'));
    if (pic.isEmpty) pic = _picCover(_asString(item, 'pic'));
    if (pic.isEmpty) pic = _picCover(_asString(item, 'imgurl'));
    if (pic.isEmpty) pic = _picCover(_asString(item, 'sizable_cover'));
    if (pic.isEmpty) pic = _picCover(_asString(item, 'flexible_cover'));
    if (pic.isEmpty) {
      final trans = item['trans_param'] as Map<String, dynamic>?;
      if (trans != null) pic = _picCover(_asString(trans, 'union_cover'));
    }

    final albumId = albumInfo?['id']?.toString() ?? item['album_id']?.toString() ?? '';
    final aaid = _longMulti(item, const ['album_audio_id', 'albumAudioId', 'aid']);

    return Song(
      id: _hashId(hash),
      name: name,
      artist: artist,
      album: album,
      picURL: pic,
      durationMs: dur,
      kugouHash: hash,
      albumId: albumId,
      albumAudioId: aaid,
      mixSongId: _longMulti(
          item, const ['mixsongid', 'mixsong_id', 'mxid', 'mix_audio_id']),
      fileId: _longMulti(item, const ['fileid', 'file_id']),
      sourceName: 'kugou',
    );
  }

  // MARK: - 拉云端"我喜欢"

  /// 拉云端我喜欢歌单的全部曲目；未登录 / 失败回调 null。
  static Future<void> syncToCloudFavorites(
      void Function(List<Song>?) onDone) async {
    if (!loggedIn()) {
      favNote = '未登录，跳过云端收藏';
      onDone(null);
      return;
    }
    favNote = '拉取云端收藏…';
    final picked = await _fetchMyLikeListId();
    final listid = picked.$1;
    final g = picked.$2;
    if (listid == 0 && g.isEmpty) {
      onDone(null);
      return;
    }
    final tracks = await _fetchTracks(g, listid);
    onDone(tracks);
  }

  static Future<(int, String)> _fetchMyLikeListId() async {
    final body = {
      'userid': KugouSigned.userid,
      'token': KugouSigned.token,
      'total_ver': 979,
      'type': 2,
      'page': 1,
      'pagesize': 30,
    };
    final json = await KugouSigned.sendCloud(
      path: '/cloudlist.service/v7/get_all_list',
      params: const {'plat': '1'},
      body: body,
      method: 'POST',
    );
    _note('歌单列表', json);
    final data = json?['data'] as Map<String, dynamic>?;
    final raw = _objList(data ?? const {}, const ['info', 'list', 'list_info', 'songs']);

    String nameOf(Map<String, dynamic> it) => _asString(it, 'name').isEmpty
        ? _asString(it, 'list_name')
        : _asString(it, 'name');
    String gidOf(Map<String, dynamic> it) => _asString(it, 'list_create_gid').isEmpty
        ? _asString(it, 'gid')
        : _asString(it, 'list_create_gid');

    bool valid(Map<String, dynamic> it) {
      final n = nameOf(it);
      final lid = _longMulti(it, const ['listid', 'list_id', 'id']);
      final g = gidOf(it);
      return n.isNotEmpty && lid != 0 && g.isNotEmpty && it['authors'] == null;
    }

    Map<String, dynamic>? chosen;
    // 优先「我喜欢」：服务端默认名就是「我喜欢」，个别账号会改名，退一步按名字含「喜欢」找。
    for (final it in raw) {
      if (nameOf(it) == '我喜欢') {
        chosen = it;
        break;
      }
    }
    if (chosen == null) {
      for (final it in raw) {
        if (nameOf(it).contains('喜欢')) {
          chosen = it;
          break;
        }
      }
    }
    if (chosen == null) {
      for (final it in raw) {
        if (valid(it)) {
          chosen = it;
          break;
        }
      }
    }

    final listid = chosen == null
        ? 0
        : _longMulti(chosen, const ['listid', 'list_id', 'id']);
    final pickedGid = chosen == null ? '' : gidOf(chosen);
    final chosenName = chosen == null ? '' : nameOf(chosen);

    if (listid != 0) Prefs.putString(_kListId, listid.toString());
    if (pickedGid.isNotEmpty) Prefs.putString(_kGid, pickedGid);
    favNote =
        '歌单列表 共${raw.length}个 有效${raw.where(valid).length} 选中[$chosenName] listid=$listid gid=$pickedGid';
    return (listid, pickedGid);
  }

  static Future<List<Song>?> _fetchTracks(String gid, int listid) async {
    if (gid.isNotEmpty) {
      final out = await _fetchTracksByGid(gid);
      if (out != null) return out;
    }
    // gid 缺失或好友歌单接口取不到时，退回自建歌单曲目接口（type=1 表示收藏歌单）。
    if (listid == 0) return null;
    final body = {
      'listid': listid,
      'userid': KugouSigned.userid,
      'type': 1,
      'page': 1,
      'pagesize': 300,
      'area_code': 1,
      'allplatform': 1,
      'show_cover': 1,
      'token': KugouSigned.token,
    };
    final json = await KugouSigned.sendCloud(
      path: '/cloudlist.service/v4/get_list_all_file_v3',
      body: body,
      method: 'POST',
    );
    _note('收藏曲目(自建)', json);
    final data = json?['data'] as Map<String, dynamic>?;
    final raw = _objList(
        data ?? const {}, const ['songs', 'list', 'list_info', 'info', 'songs_info']);
    final out = raw.map(_parseSong).whereType<Song>().toList();
    favNote = '收藏曲目(自建) 候选${raw.length} 解析${out.length}';
    return out.isEmpty ? null : out;
  }

  static Future<List<Song>?> _fetchTracksByGid(String gid) async {
    final extra = <String, String>{
      'global_collection_id': gid,
      'area_code': '1',
      'begin_idx': '0',
      'plat': '1',
      'type': '1',
      'mode': '1',
      'personal_switch': '1',
      'extend_fields': 'abtags,hot_cmt,popularization',
      'pagesize': '100',
    };
    final json = await KugouSigned.sendCloud(
      path: '/pubsongs/v2/get_other_list_file_nofilt',
      params: extra,
      method: 'GET',
    );
    _note('歌单曲目', json);
    final data = json?['data'] as Map<String, dynamic>?;
    final raw = _objList(
        data ?? const {}, const ['songs', 'list', 'list_info', 'info', 'songs_info']);
    final keys = (data ?? const {}).keys.join(',');
    final listVal = data?['list'];
    final listType = listVal == null ? 'null' : listVal.runtimeType.toString();
    final out = raw.map(_parseSong).whereType<Song>().toList();
    favNote = '曲目 data=[$keys] list=$listType 候选${raw.length} 解析${out.length}';
    return out.isEmpty ? null : out;
  }

  // MARK: - 上云加歌 / 删歌

  /// 加歌到云端我喜欢；listid 未拿到时先拉一次。成功回调 true。
  static Future<void> addToCloud(
      Song song, void Function(bool) onDone) async {
    if (!loggedIn()) {
      onDone(false);
      return;
    }
    var lid = _listId();
    if (lid == '0' || lid.isEmpty) {
      final picked = await _fetchMyLikeListId();
      lid = picked.$1.toString();
    }
    if (lid == '0' || lid.isEmpty) {
      onDone(false);
      return;
    }
    final aid = int.tryParse(
            (song.albumId ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ??
        0;
    final res = {
      'number': 1,
      'name': song.name,
      'hash': song.kugouHash ?? '',
      'size': 0,
      'sort': 0,
      'timelen': 0,
      'bitrate': 0,
      'album_id': aid,
      'mixsongid': song.mixSongId,
    };
    final body = {
      'userid': KugouSigned.userid,
      'token': KugouSigned.token,
      'listid': int.tryParse(lid) ?? 0,
      'list_ver': 0,
      'type': 0,
      'slow_upload': 1,
      'scene': 'false;null',
      'data': [res],
    };
    final now = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final json = await KugouSigned.sendCloud(
      path: '/cloudlist.service/v6/add_song',
      params: {'last_time': now, 'last_area': 'gztx'},
      body: body,
      method: 'POST',
    );
    _note('加歌上云', json);
    final ok = (json?['status'] as int?) == 1 ||
        (json?['error_code'] as int?) == 0 ||
        json?['data'] != null;
    onDone(ok);
  }

  /// 从云端我喜欢删除；本地新增尚未上云的歌没有 fileid，跳过云端删除。成功回调 true。
  static Future<void> removeFromCloud(
      Song song, void Function(bool) onDone) async {
    if (!loggedIn() || song.fileId == 0) {
      onDone(false);
      return;
    }
    var lid = _listId();
    if (lid.isEmpty || lid == '0') {
      final picked = await _fetchMyLikeListId();
      lid = picked.$1 == 0 ? '' : picked.$1.toString();
    }
    if (lid.isEmpty || lid == '0') {
      onDone(false);
      return;
    }
    final body = {
      'listid': int.tryParse(lid) ?? 0,
      'userid': KugouSigned.userid,
      'data': [
        {'fileid': song.fileId}
      ],
      'type': 0,
      'token': KugouSigned.token,
      'list_ver': 0,
    };
    final json = await KugouSigned.sendCloud(
      path: '/cloudlist.service/v4/delete_songs',
      body: body,
      method: 'POST',
    );
    _note('取消上云', json);
    final ok = (json?['status'] as int?) == 1 ||
        (json?['error_code'] as int?) == 0;
    onDone(ok);
  }

  // MARK: - 历史上报（轻量：不接 CSCC 二进制埋点）

  /// 播放结束上报一条听歌历史；mxid 取 mixsongid，缺失则跳过。
  static Future<void> reportHistory(Song song) async {
    if (!loggedIn() || song.mixSongId == 0) return;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final body = {
      'songs': [
        {'mxid': song.mixSongId, 'op': 1, 'ot': now, 'pc': 1}
      ],
      'token': KugouSigned.token,
      'userid': KugouSigned.userid,
    };
    final json = await KugouSigned.sendCloud(
      path: '/playhistory/v1/upload_songs',
      params: const {'plat': '3'},
      body: body,
      method: 'POST',
    );
    _note('历史上报', json);
  }
}
