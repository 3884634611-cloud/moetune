import 'dart:async';

import '../models/song.dart';
import 'kugou_signed.dart';
import 'prefs.dart';

/// 云端多歌单（自建歌单）网关，复用 [KugouSigned] 签名链路：
///  - 拉歌单列表  POST /v7/get_all_list（cloudlist.service.kugou.com）
///  - 拉歌单曲目  POST /v4/get_list_all_file_v3
///  - 新建歌单    POST /cloudlist.service/v5/add_list
///  - 加歌        POST /cloudlist.service/v6/add_song
///  - 删歌        POST /v4/delete_songs（按歌单内 fileid）
/// 未登录或云端不可用时静默失败，不影响本地歌单。解析范式对齐 [KugouFavorites]。
class KugouPlaylists {
  KugouPlaylists._();

  /// 最近一次云端歌单同步诊断，账号页可小字展示。
  static String note = '';

  static bool loggedIn() =>
      Prefs.getString('kugouToken').isNotEmpty &&
      Prefs.getInt('kugouUserid') != 0;

  // MARK: - 解析辅助（对齐 KugouFavorites）

  static String _asString(Map<String, dynamic> m, String k) =>
      (m[k] as String?) ?? '';

  static int _toInt(dynamic v) {
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static int _asInt(Map<String, dynamic> m, String k) => _toInt(m[k]);

  static int _longMulti(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = _asInt(m, k);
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

    final albumId =
        albumInfo?['id']?.toString() ?? item['album_id']?.toString() ?? '';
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
      mixSongId:
          _longMulti(item, const ['mixsongid', 'mixsong_id', 'mxid', 'mix_audio_id']),
      fileId: _longMulti(item, const ['fileid', 'file_id']),
      sourceName: 'kugou',
    );
  }

  // MARK: - 拉歌单列表

  /// 拉取云端自建歌单列表；未登录 / 失败回调 null。
  static Future<List<Playlist>?> fetchLists() async {
    if (!loggedIn()) {
      note = '未登录，跳过云端歌单';
      return null;
    }
    note = '拉取云端歌单…';
    final body = {
      'userid': KugouSigned.userid,
      'token': KugouSigned.token,
      'total_ver': 979,
      'type': 2,
      'page': 1,
      'pagesize': 100,
    };
    final spec = KugouSigned.request(
      path: '/cloudlist.service/v7/get_all_list',
      params: const {'plat': '1'},
      body: body,
      method: 'POST',
    );

    final json = await _send(spec);
    final data = json?['data'] as Map<String, dynamic>?;
    final raw = _objList(
        data ?? const {}, const ['info', 'list', 'list_info', 'songs']);

    final out = <Playlist>[];
    for (final it in raw) {
      final name = _asString(it, 'name').isEmpty
          ? _asString(it, 'list_name')
          : _asString(it, 'name');
      final listid = _longMulti(it, const ['listid', 'list_id', 'id']);
      final gid = _asString(it, 'list_create_gid').isEmpty
          ? _asString(it, 'gid')
          : _asString(it, 'list_create_gid');
      if (name.isEmpty || listid == 0) continue;
      var cover = _picCover(_asString(it, 'pic'));
      if (cover.isEmpty) cover = _picCover(_asString(it, 'cover'));
      if (cover.isEmpty) cover = _picCover(_asString(it, 'imgurl'));
      final count = _longMulti(
          it, const ['song_count', 'count', 'filenum', 'song_num', 'songs_count']);
      out.add(Playlist(
        id: listid,
        gid: gid,
        name: name,
        cover: cover,
        count: count,
      ));
    }
    note = '云端歌单 候选${raw.length} 解析${out.length}';
    return out;
  }

  // MARK: - 拉歌单曲目

  /// 拉指定歌单全部曲目；listid 为云端歌单 id，type 0 自建 / 1 收藏。
  static Future<List<Song>?> fetchTracks(String listid, {int type = 0}) async {
    if (!loggedIn() || listid.isEmpty) return null;
    final body = {
      'listid': int.tryParse(listid) ?? 0,
      'userid': KugouSigned.userid,
      'type': type,
      'page': 1,
      'pagesize': 300,
      'area_code': 1,
      'allplatform': 1,
      'show_cover': 1,
      'token': KugouSigned.token,
    };
    final spec = KugouSigned.request(
      path: '/cloudlist.service/v4/get_list_all_file_v3',
      params: const {},
      body: body,
      method: 'POST',
    );

    final json = await _send(spec);
    final data = json?['data'] as Map<String, dynamic>?;
    final raw = _objList(
        data ?? const {}, const ['songs', 'list', 'list_info', 'info', 'songs_info']);
    final out = raw.map(_parseSong).whereType<Song>().toList();
    note = '歌单曲目 候选${raw.length} 解析${out.length}';
    return out.isEmpty ? null : out;
  }

  // MARK: - 新建歌单

  /// 新建云端自建歌单，返回 (listid, gid)；失败返回 ('', '')。
  static Future<(String, String)> createList(String name) async {
    if (!loggedIn()) return ('', '');
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final body = {
      'userid': KugouSigned.userid,
      'token': KugouSigned.token,
      'total_ver': 0,
      'name': name,
      'type': 0,
      'source': 1,
      'is_pri': 0,
      'list_create_userid': 0,
      'list_create_listid': 0,
      'list_create_gid': '',
      'from_shupinmv': 0,
    };
    final spec = KugouSigned.request(
      path: '/cloudlist.service/v5/add_list',
      params: {'last_time': now.toString(), 'last_area': 'gztx'},
      body: body,
      method: 'POST',
    );
    final json = await _send(spec);
    final data = json?['data'] as Map<String, dynamic>?;
    final listid = data != null
        ? _longMulti(data, const ['listid', 'list_id', 'id']).toString()
        : '';
    final gid = data != null
        ? (_asString(data, 'list_create_gid').isEmpty
            ? _asString(data, 'gid')
            : _asString(data, 'list_create_gid'))
        : '';
    note = '新建歌单 listid=$listid gid=$gid';
    return (listid == '0' ? '' : listid, gid);
  }

  // MARK: - 上云加歌 / 删歌

  /// 加歌到指定云端歌单；成功回调 true。
  static Future<void> addSong(String listid, Song song, void Function(bool) onDone) async {
    if (!loggedIn() || listid.isEmpty) {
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
      'listid': int.tryParse(listid) ?? 0,
      'list_ver': 0,
      'type': 0,
      'slow_upload': 1,
      'scene': 'false;null',
      'data': [res],
    };
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final spec = KugouSigned.request(
      path: '/cloudlist.service/v6/add_song',
      params: {'last_time': now.toString(), 'last_area': 'gztx'},
      body: body,
      method: 'POST',
    );
    final json = await _send(spec);
    final ok = (json?['status'] as int?) == 1 ||
        (json?['error_code'] as int?) == 0 ||
        json?['data'] != null;
    note = '加歌上云 ${ok ? 'ok' : 'fail'}';
    onDone(ok);
  }

  /// 从指定云端歌单删除；本地新增尚未上云的歌没有 fileid，跳过云端删除。
  static Future<void> removeSong(
      String listid, Song song, void Function(bool) onDone) async {
    if (!loggedIn() || listid.isEmpty || song.fileId == 0) {
      onDone(false);
      return;
    }
    final body = {
      'listid': int.tryParse(listid) ?? 0,
      'userid': KugouSigned.userid,
      'data': [
        {'fileid': song.fileId}
      ],
      'type': 0,
      'token': KugouSigned.token,
      'list_ver': 0,
    };
    final spec = KugouSigned.request(
      path: '/cloudlist.service/v4/delete_songs',
      params: const {},
      body: body,
      method: 'POST',
    );
    final json = await _send(spec);
    final ok = (json?['status'] as int?) == 1 ||
        (json?['error_code'] as int?) == 0;
    note = '删歌上云 ${ok ? 'ok' : 'fail'}';
    onDone(ok);
  }

  // MARK: - 发送封装

  static Future<Map<String, dynamic>?> _send(RequestSpec? spec) {
    final completer = Completer<Map<String, dynamic>?>();
    KugouSigned.send(spec, (json) => completer.complete(json));
    return completer.future;
  }
}
