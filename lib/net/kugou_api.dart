import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../models/song.dart';
import 'http_client.dart';
import 'kugou_signed.dart';
import 'lyric_parser.dart';
import 'taste_profile.dart';

/// 酷狗公开搜索 / 榜单 / 歌单 / 歌词接口，对齐安卓 `net/KugouAPI.kt`。只走酷狗。
class KugouAPI {
  static const String _ua =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';

  static String lastPlaylistError = '';
  static String lastDailyError = '';

  static const List<String> _mixKeys = ['mixsongid', 'mixsong_id', 'mxid', 'mix_audio_id'];
  static const List<String> _fileKeys = ['fileid', 'file_id'];

  // MARK: - 裸 GET（mobilecdn / m.kugou / lyrics）

  static Future<Map<String, dynamic>?> _fetch(String url) async {
    try {
      final resp = await Http.client.get<dynamic>(
        url,
        options: Options(
          headers: const {'User-Agent': _ua, 'Referer': 'https://www.kugou.com/'},
          responseType: ResponseType.plain,
        ),
      );
      return Http.parseMap(resp.data?.toString() ?? '');
    } catch (_) {
      return null;
    }
  }

  // MARK: - 解析辅助

  static String _cover(String? s) =>
      (s == null || s.isEmpty) ? '' : s.replaceAll('{size}', '240');

  static int _hashId(String hash) {
    if (hash.length < 7) return 0;
    final v = int.tryParse(hash.substring(0, 7), radix: 16) ?? 0;
    return -math.max(v, 1);
  }

  static String _asString(Map<String, dynamic> m, String k) =>
      (m[k] as String?) ?? '';

  static int _asInt(Map<String, dynamic> m, String k) {
    final v = m[k];
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static List<Map<String, dynamic>> _objList(Map<String, dynamic> m, String k) {
    final v = m[k];
    if (v is List) {
      return v.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  static int _asLong(Map<String, dynamic> m, String k) {
    final v = m[k];
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static int _longMulti(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = _asLong(m, k);
      if (v != 0) return v;
    }
    return 0;
  }

  // MARK: - 搜索

  static Future<List<Song>> search(String keyword) async {
    final encoded = Uri.encodeComponent(keyword);
    final url =
        'http://mobilecdn.kugou.com/api/v3/search/song?format=json&keyword=$encoded&page=1&pagesize=20&showtype=1';
    final json = await _fetch(url);
    final data = json?['data'] as Map<String, dynamic>?;
    final info = data == null ? const <Map<String, dynamic>>[] : _objList(data, 'info');
    final out = <Song>[];
    for (final item in info) {
      final hash = _asString(item, 'hash');
      if (hash.isEmpty) continue;
      final name = _asString(item, 'songname').isEmpty ? '未知歌曲' : _asString(item, 'songname');
      final singer = _asString(item, 'singername').isEmpty ? '未知歌手' : _asString(item, 'singername');
      final album = _asString(item, 'album_name');
      final duration = _asInt(item, 'duration');
      final albumId = item['album_id']?.toString() ?? '';
      var pic = '';
      final trans = item['trans_param'] as Map<String, dynamic>?;
      if (trans != null) pic = _cover(trans['union_cover'] as String?);
      out.add(Song(
        id: _hashId(hash),
        name: name,
        artist: singer,
        album: album,
        picURL: pic,
        durationMs: duration * 1000,
        kugouHash: hash,
        // 搜索回包自带 SQ（flac）hash，之前没解析会导致 flac 档只能拿 128 的 hash 去猜。
        kugouFlacHash: _asString(item, 'sqhash').isEmpty ? null : _asString(item, 'sqhash'),
        albumId: albumId,
        albumAudioId: _longMulti(item, const ['album_audio_id', 'albumAudioId', 'aid']),
        mixSongId: _longMulti(item, _mixKeys),
        sourceName: 'kugou',
      ));
    }
    return out;
  }

  /// 播放地址兜底（m.kugou.com playInfo）。
  static Future<(String? url, int br, String type)> playInfo(String hash) async {
    final json = await _fetch('https://m.kugou.com/app/i/getSongInfo.php?cmd=playInfo&hash=$hash');
    if (json == null) return (null, 0, '');
    final raw = _asString(json, 'url');
    if (raw.isEmpty) return (null, 0, '');
    var br = 0;
    final v = json['bitRate'];
    if (v is int) {
      br = v;
    } else if (v is String) {
      br = int.tryParse(v) ?? 0;
    }
    final ext = _asString(json, 'extName').isEmpty
        ? raw.substringAfterLast('.', 'mp3')
        : _asString(json, 'extName');
    return (raw, br, ext.toUpperCase());
  }

  // MARK: - 歌词

  static Future<List<LyricLine>> lyric(String hash, int durationMs) async {
    final json = await _fetch(
        'https://lyrics.kugou.com/search?ver=1&man=yes&client=pc&keyword=&duration=${durationMs ~/ 1000}&hash=$hash');
    final candidates = json == null ? const <Map<String, dynamic>>[] : _objList(json, 'candidates');
    final first = candidates.isEmpty ? null : candidates.first;
    final id = first == null ? '' : _asString(first, 'id');
    final accesskey = first == null ? '' : _asString(first, 'accesskey');
    final adjust = first == null ? 0 : _asInt(first, 'adjust');
    if (id.isEmpty || accesskey.isEmpty) return const [];

    final dl = await _fetch(
        'https://lyrics.kugou.com/download?ver=1&client=pc&id=$id&accesskey=$accesskey&fmt=lrc&charset=utf8');
    final content = dl == null ? '' : _asString(dl, 'content');
    if (content.isEmpty) return const [];
    final bytes = base64Decode(content);
    final text = utf8.decode(bytes, allowMalformed: true).replaceAll('\r\n', '\n');
    return LyricParser.parse(text, candidateOffsetMs: adjust.toDouble());
  }

  // MARK: - 排行榜

  static Future<List<Song>> rankSongs(int rankId,
      {int page = 1, int size = 30}) async {
    const keys = [
      'show_portrait_mv', 'show_type_total', 'filter_original_remarks', 'area_code',
      'pagesize', 'rank_cid', 'type', 'page', 'rank_id'
    ];
    const values = <String, int>{
      'show_portrait_mv': 1, 'show_type_total': 1, 'filter_original_remarks': 1,
      'area_code': 1, 'pagesize': 30, 'rank_cid': 0, 'type': 1, 'page': 1, 'rank_id': 0
    };
    final bodyMap = <String, int>{...values, 'pagesize': size, 'page': page, 'rank_id': rankId};
    final rawBody = '{${keys.map((k) => '"$k":${bodyMap[k]}').join(',')}}';

    final spec = KugouSigned.request(
      path: '/openapi/kmr/v2/rank/audio',
      params: const {},
      rawBody: rawBody,
      method: 'POST',
      base: 'https://gateway.kugou.com',
    );
    spec?.headers['kg-tid'] = '369';
    spec?.headers['Content-Type'] = 'application/json';

    final json = await _send(spec);
    final data = json?['data'] as Map<String, dynamic>?;
    final list = data == null ? const <Map<String, dynamic>>[] : _objList(data, 'songlist');
    final out = <Song>[];
    for (final item in list) {
      final audio = item['audio_info'] as Map<String, dynamic>? ?? const {};
      final album = item['album_info'] as Map<String, dynamic>? ?? const {};
      final hash320 = _asString(audio, 'hash_320');
      final hashFlac = _asString(audio, 'hash_flac');
      final hash128 = _asString(audio, 'hash_128');
      // audio_info 里 24bit Hi-Res 只有这一路 hash（配套 bitrate_high / filesize_high）。
      final hashHigh = _asString(audio, 'hash_high');
      final hash = hash320.isNotEmpty ? hash320 : (hashFlac.isNotEmpty ? hashFlac : hash128);
      if (hash.isEmpty) continue;
      final name = _asString(item, 'songname').isEmpty ? '未知歌曲' : _asString(item, 'songname');
      final artist = _asString(item, 'author_name').isEmpty ? '未知歌手' : _asString(item, 'author_name');
      final albumName = _asString(album, 'album_name');
      final duration = (audio['duration_128'] as int?) ?? (audio['duration_320'] as int?) ?? 0;
      final pic = _cover(_asString(album, 'sizable_cover'));
      final aaid = _asInt(item, 'album_audio_id');
      out.add(Song(
        id: -math.max(aaid.abs(), 1),
        name: name,
        artist: artist,
        album: albumName,
        picURL: pic,
        durationMs: duration,
        kugouHash: hash,
        kugouFlacHash: hashFlac.isEmpty ? null : hashFlac,
        kugouHiresHash: hashHigh.isEmpty ? null : hashHigh,
        albumId: (item['album_id'] as int?)?.toString() ?? '0',
        albumAudioId: aaid,
        mixSongId: _longMulti(item, _mixKeys),
        sourceName: 'kugou',
      ));
    }
    return out;
  }

  // MARK: - 每日推荐

  static Future<List<Song>> dailySongs() async {
    final spec = KugouSigned.request(
      path: '/everyday_song_recommend',
      params: const {},
      body: {'platform': 'android', 'userid': KugouSigned.userid},
      method: 'POST',
    );
    spec?.headers['x-router'] = 'everydayrec.service.kugou.com';
    final json = await _send(spec);
    final data = json?['data'] as Map<String, dynamic>?;
    final list = data == null ? const <Map<String, dynamic>>[] : _objList(data, 'song_list');
    final out = <Song>[];
    for (final item in list) {
      final hash = _asString(item, 'hash');
      if (hash.isEmpty) continue;
      final name = _asString(item, 'songname').isEmpty ? '未知歌曲' : _asString(item, 'songname');
      final artist = _asString(item, 'author_name');
      final album = _asString(item, 'album_name');
      final sec = _asInt(item, 'time_length');
      var pic = _cover(_asString(item, 'sizable_cover'));
      if (pic.isEmpty) {
        final trans = item['trans_param'] as Map<String, dynamic>?;
        if (trans != null) pic = _cover(trans['union_cover'] as String?);
      }
      final flac = _asString(item, 'hash_flac');
      // 日推回包目前不带 hash_high（只有 hash_flac），仍照常解析，接口哪天补上就直接生效。
      final high = _asString(item, 'hash_high');
      out.add(Song(
        id: _hashId(hash),
        name: name,
        artist: artist,
        album: album,
        picURL: pic,
        durationMs: sec * 1000,
        kugouHash: hash,
        kugouFlacHash: flac.isEmpty ? null : flac,
        kugouHiresHash: high.isEmpty ? null : high,
        albumId: item['album_id']?.toString() ?? '',
        albumAudioId: _longMulti(item, const ['album_audio_id', 'albumAudioId', 'aid']),
        mixSongId: _longMulti(item, _mixKeys),
        sourceName: 'kugou',
      ));
    }
    return out;
  }

  // MARK: - 每日推荐（本地加权）

  /// 每日推荐：酷狗 `/everyday_song_recommend` 只当候选池，
  /// 再叠本机口味画像（常听歌手 / 新鲜度）重排后取前 30。
  ///
  /// 池子 = 酷狗每日 30 首 + 新歌榜 + 飙升榜。榜单接口失败就跳过，
  /// 只用酷狗每日那 30 首，不会因此推不出歌。
  static Future<List<Song>> dailySongsPersonalized() async {
    final daily = await dailySongs();
    final pool = <Song>[];
    final bias = <String, double>{};
    final seen = <String>{};

    void push(Song s, double base) {
      final k = TasteProfile.keyOf(s);
      if (!seen.add(k)) return;
      pool.add(s);
      bias[k] = base;
    }

    for (var i = 0; i < daily.length; i++) {
      final pos = daily.length <= 1 ? 1.0 : 1.0 - 0.7 * (i / (daily.length - 1));
      push(daily[i], 0.55 + 0.45 * pos);
    }

    for (final rankId in const [74534, 6666]) {
      final list = await rankSongs(rankId, size: 30);
      for (var i = 0; i < list.length; i++) {
        final pos = list.length <= 1 ? 1.0 : 1.0 - 0.8 * (i / (list.length - 1));
        push(list[i], 0.35 + 0.35 * pos);
      }
    }

    if (pool.length <= 30) return pool;
    final ranked = TasteProfile.rank(pool, bias: bias);
    return ranked.take(30).toList();
  }

  // MARK: - 推荐歌单

  static Future<List<Playlist>> playlists() async {
    final now = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final key = KugouSigned.md5('${KugouSigned.appid}${KugouSigned.stdSalt}${KugouSigned.clientver}$now');
    final special = {
      'withtag': 1, 'withsong': 1, 'sort': 1, 'ugc': 1,
      'is_selected': 0, 'withrecommend': 1, 'area_code': 1, 'categoryid': 0,
    };
    final body = {
      'appid': KugouSigned.appid,
      'mid': KugouSigned.mid,
      'clientver': KugouSigned.clientver,
      'platform': 'android',
      'clienttime': now,
      'userid': KugouSigned.userid,
      'module_id': 1,
      'page': 1,
      'pagesize': 30,
      'key': key,
      'special_recommend': special,
      'req_multi': 1,
      'retrun_min': 5,
      'return_special_falg': 1,
    };
    final spec = KugouSigned.request(
      path: '/v2/special_recommend',
      params: const {},
      body: body,
      method: 'POST',
    );
    spec?.headers['x-router'] = 'specialrec.service.kugou.com';

    final json = await _send(spec);
    if (json == null) {
      lastPlaylistError = '无响应：${KugouSigned.lastRaw}';
      return const [];
    }
    final data = json['data'] as Map<String, dynamic>?;
    if (data == null) {
      final ec = (json['error_code'] as int?) ?? (json['errcode'] as int?) ?? -1;
      final em = (json['error_msg'] as String?) ?? (json['errmsg'] as String?) ?? '';
      lastPlaylistError = 'error_code=$ec $em ${KugouSigned.lastRaw}';
      return const [];
    }
    lastPlaylistError = '';
    final list = _objList(data, 'special_list');
    final out = <Playlist>[];
    for (final item in list) {
      final gid = _asString(item, 'global_collection_id');
      final sid = _asLong(item, 'specialid');
      final name = _asString(item, 'specialname').isEmpty ? '未知歌单' : _asString(item, 'specialname');
      var pic = _cover(_asString(item, 'flexible_cover'));
      if (pic.isEmpty) pic = _cover(_asString(item, 'imgurl'));
      if (pic.isEmpty) pic = _cover(_asString(item, 'pic'));
      final count = _asInt(item, 'collectcount');
      out.add(Playlist(id: sid, gid: gid, name: name, cover: pic, count: count));
    }
    return out;
  }

  // MARK: - 歌单曲目

  static Future<List<Song>> playlistTracks(String gid) async {
    final extra = <String, String>{
      'global_collection_id': gid,
      'area_code': '1',
      'begin_idx': '0',
      'plat': '1',
      'type': '1',
      'mode': '1',
      'personal_switch': '1',
      'extend_fields': 'abtags,hot_cmt,popularization',
      'pagesize': '30',
    };
    final spec = KugouSigned.request(
      path: '/pubsongs/v2/get_other_list_file_nofilt',
      params: extra,
      method: 'GET',
    );
    final json = await _send(spec);
    if (json == null) {
      lastPlaylistError = '曲目无响应：${KugouSigned.lastRaw}';
      return const [];
    }
    final data = json['data'] as Map<String, dynamic>?;
    if (data == null) {
      final ec = (json['error_code'] as int?) ?? (json['errcode'] as int?) ?? -1;
      final em = (json['error_msg'] as String?) ?? (json['errmsg'] as String?) ?? '';
      lastPlaylistError = '曲目 error_code=$ec $em ${KugouSigned.lastRaw}';
      return const [];
    }
    lastPlaylistError = '';
    final list = _objList(data, 'songs');
    final out = <Song>[];
    for (final item in list) {
      final hash = _asString(item, 'hash');
      if (hash.isEmpty) continue;
      var artist = '';
      final singers = item['singerinfo'] as List?;
      if (singers != null) {
        artist = singers
            .whereType<Map<String, dynamic>>()
            .map((e) => _asString(e, 'name'))
            .join(' / ');
      }
      var name = _asString(item, 'name').isEmpty ? '未知歌曲' : _asString(item, 'name');
      if (artist.isNotEmpty && name.startsWith('$artist - ')) {
        name = name.substring(artist.length + 3);
      } else if (artist.isEmpty) {
        final sep = name.indexOf(' - ');
        if (sep >= 0) {
          artist = name.substring(0, sep);
          name = name.substring(sep + 3);
        }
      }
      final albumInfo = item['albuminfo'] as Map<String, dynamic>?;
      final album = albumInfo == null ? '' : _asString(albumInfo, 'name');
      final dur = _asInt(item, 'timelen');
      var pic = _cover(_asString(item, 'cover'));
      if (pic.isEmpty) {
        final trans = item['trans_param'] as Map<String, dynamic>?;
        if (trans != null) pic = _cover(trans['union_cover'] as String?);
      }
      final albumId = albumInfo?['id']?.toString() ?? item['album_id']?.toString() ?? '';
      final aaid = _longMulti(item, const ['album_audio_id', 'albumAudioId', 'aid']);
      out.add(Song(
        id: _hashId(hash),
        name: name,
        artist: artist,
        album: album,
        picURL: pic,
        durationMs: dur,
        kugouHash: hash,
        albumId: albumId,
        albumAudioId: aaid,
        mixSongId: _longMulti(item, _mixKeys),
        fileId: _longMulti(item, _fileKeys),
        sourceName: 'kugou',
      ));
    }
    return out;
  }

  // MARK: - 签名请求封装

  static Future<Map<String, dynamic>?> _send(RequestSpec? spec) {
    final completer = Completer<Map<String, dynamic>?>();
    KugouSigned.send(spec, (json) => completer.complete(json));
    return completer.future;
  }
}

extension _StringExt on String {
  String substringAfterLast(String separator, String fallback) {
    final idx = lastIndexOf(separator);
    return idx < 0 ? fallback : substring(idx + separator.length);
  }
}
