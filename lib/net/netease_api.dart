
import 'package:dio/dio.dart';

import '../models/audio_quality.dart';
import '../models/song.dart';
import 'http_client.dart';
import 'lyric_parser.dart';

/// 一次网易云取址的结果（`/api/song/enhance/player/url/v1`）。
class NeteaseUrlResult {
  final String? url;
  final int br;
  final String type;
  final String level;
  final bool trial;
  final int code;

  const NeteaseUrlResult({
    required this.url,
    required this.br,
    required this.type,
    required this.level,
    required this.trial,
    required this.code,
  });

  bool get isFlac => type.toUpperCase().contains('FLAC');
}

/// 网易云音乐网页/客户端公开接口（纯明文 `/api`，不需要 weapi 加密）。
///
/// 只覆盖本应用用到的：搜索、歌单（榜单）曲目、播放地址、歌词、账号信息、扫码登录。
/// 登录态由 [cookie] 传入（形如 `MUSIC_U=...; __csrf=...; os=pc`）。
class NeteaseAPI {
  NeteaseAPI._();

  static const String _ua =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  /// 最近一次取址过程（降档 / 重试记录），播放页「音质诊断」直接读它。
  static String attemptLog = '';

  static Map<String, String> _headers(String cookie) => {
        'User-Agent': _ua,
        'Referer': 'https://music.163.com/',
        'Origin': 'https://music.163.com',
        if (cookie.isNotEmpty) 'Cookie': cookie,
      };

  static Future<Map<String, dynamic>?> _post(
    String path,
    Map<String, String> data, {
    String cookie = '',
  }) async {
    try {
      final resp = await Http.client.post<String>(
        'https://music.163.com$path',
        data: data,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          headers: _headers(cookie),
        ),
      );
      return Http.parseMap(resp.data ?? '');
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const {},
    String cookie = '',
  }) async {
    try {
      final resp = await Http.client.get<String>(
        'https://music.163.com$path',
        queryParameters: query,
        options: Options(
          responseType: ResponseType.plain,
          headers: _headers(cookie),
        ),
      );
      return Http.parseMap(resp.data ?? '');
    } catch (_) {
      return null;
    }
  }

  static int _asInt(Object? v) {
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static String _pic(String raw) {
    if (raw.isEmpty) return '';
    final https = raw.replaceFirst('http://', 'https://');
    return https.contains('?') ? https : '$https?param=240y240';
  }

  static Song _songFromMap(Map<String, dynamic> s) {
    final id = _asInt(s['id']);
    final artistsRaw = s['ar'] ?? s['artists'];
    final artist = artistsRaw is List
        ? artistsRaw
            .whereType<Map>()
            .map((e) => (e['name'] ?? '').toString())
            .where((e) => e.isNotEmpty)
            .join(' / ')
        : '';
    final albumMap = (s['al'] ?? s['album']) as Map?;
    final album = (albumMap?['name'] ?? '').toString();
    final pic = (albumMap?['picUrl'] ?? '').toString();
    final dt = _asInt(s['dt'] ?? s['duration']);
    return Song(
      id: id,
      neteaseId: id,
      name: (s['name'] ?? '未知歌曲').toString(),
      artist: artist.isEmpty ? '未知歌手' : artist,
      album: album,
      picURL: _pic(pic),
      durationMs: dt,
      sourceName: 'netease',
    );
  }

  // MARK: - 搜索

  static Future<List<Song>> search(String keyword, {String cookie = ''}) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final json = await _post(
      '/api/cloudsearch/pc',
      {'s': kw, 'type': '1', 'limit': '30', 'offset': '0'},
      cookie: cookie,
    );
    final result = json?['result'] as Map<String, dynamic>?;
    final songs = result?['songs'];
    if (songs is! List) return const [];
    final out = <Song>[];
    for (final item in songs.whereType<Map>()) {
      final m = Map<String, dynamic>.from(item);
      if (_asInt(m['id']) <= 0) continue;
      out.add(_songFromMap(m));
    }
    return out;
  }

  // MARK: - 榜单 / 歌单曲目

  static Future<List<Song>> playlistSongs(int playlistId, {int limit = 100, String cookie = ''}) async {
    final json = await _get(
      '/api/v6/playlist/detail',
      query: {'id': '$playlistId', 'n': '$limit', 's': '0'},
      cookie: cookie,
    );
    final playlist = json?['playlist'] as Map<String, dynamic>?;
    final tracks = playlist?['tracks'];
    if (tracks is! List) return const [];
    final out = <Song>[];
    for (final item in tracks.whereType<Map>()) {
      final m = Map<String, dynamic>.from(item);
      if (_asInt(m['id']) <= 0) continue;
      out.add(_songFromMap(m));
    }
    return out;
  }

  // MARK: - 每日推荐 / 推荐歌单

  /// 最近一次推荐列表失败原因（展示用）。
  static String lastListError = '';

  /// 每日推荐歌曲（需要登录态 Cookie；未登录/失效返回空）。
  static Future<List<Song>> recommendSongs({required String cookie}) async {
    try {
      final json = await _get(
        '/api/v3/discovery/recommend/songs',
        query: {'timestamp': '${DateTime.now().millisecondsSinceEpoch}'},
        cookie: cookie,
      );
      if (json == null) {
        lastListError = '每日推荐无响应';
        return const [];
      }
      final code = _asInt(json['code']);
      if (code != 200) {
        lastListError = '每日推荐返回 code=$code';
        return const [];
      }
      final data = json['data'];
      final songs = data is Map ? data['dailySongs'] : null;
      if (songs is! List) {
        lastListError = '每日推荐数据为空（需要登录态）';
        return const [];
      }
      final out = <Song>[];
      for (final item in songs.whereType<Map>()) {
        final m = Map<String, dynamic>.from(item);
        if (_asInt(m['id']) <= 0) continue;
        out.add(_songFromMap(m));
      }
      lastListError = out.isEmpty ? '网易云每日推荐为空' : '';
      return out;
    } catch (e) {
      lastListError = '每日推荐异常：$e';
      return const [];
    }
  }

  /// 推荐歌单（个性化歌单，带登录 Cookie 时为「猜你喜欢」）。
  static Future<List<Playlist>> personalizedPlaylists({
    required String cookie,
    int limit = 30,
  }) async {
    try {
      final json = await _get(
        '/api/personalized/playlist',
        query: {'limit': '$limit'},
        cookie: cookie,
      );
      if (json == null) {
        lastListError = '推荐歌单无响应';
        return const [];
      }
      final result = json['result'];
      if (result is! List) {
        lastListError = '推荐歌单返回 code=${_asInt(json['code'])}';
        return const [];
      }
      final out = <Playlist>[];
      for (final item in result.whereType<Map>()) {
        final m = Map<String, dynamic>.from(item);
        final id = _asInt(m['id']);
        if (id <= 0) continue;
        final name = (m['name'] ?? '推荐歌单').toString();
        final pic = _pic((m['picUrl'] ?? m['coverImgUrl'] ?? '').toString());
        final count = _asInt(m['playCount'] ?? m['playcount'] ?? 0);
        out.add(Playlist(
          id: id,
          gid: 'netease:$id',
          name: name,
          cover: pic,
          count: count,
          sourceName: 'netease',
        ));
      }
      lastListError = out.isEmpty ? '网易云推荐歌单为空' : '';
      return out;
    } catch (e) {
      lastListError = '推荐歌单异常：$e';
      return const [];
    }
  }

  // MARK: - 取址

  static Future<NeteaseUrlResult> _fetchUrl(
    Song song,
    String level,
    String encodeType, {
    required String cookie,
  }) async {
    final id = song.neteaseId > 0 ? song.neteaseId : song.id;
    final json = await _post(
      '/api/song/enhance/player/url/v1',
      {
        'ids': '[$id]',
        'level': level,
        'encodeType': encodeType,
      },
      cookie: cookie,
    );
    final data = json?['data'];
    if (data is! List || data.isEmpty) {
      return NeteaseUrlResult(
        url: null, br: 0, type: '', level: level, trial: false, code: 0,
      );
    }
    final m = Map<String, dynamic>.from(data.first as Map);
    var url = (m['url'] as String?) ?? '';
    if (url.isNotEmpty) url = url.replaceFirst('http://', 'https://');
    final enc = (m['encodeType'] as String?) ?? '';
    var type = enc.isNotEmpty
        ? enc.toUpperCase()
        : (url.contains('.flac') ? 'FLAC' : 'MP3');
    if (type == 'MP3' && url.toLowerCase().contains('.flac')) type = 'FLAC';
    return NeteaseUrlResult(
      url: url.isEmpty ? null : url,
      br: _asInt(m['br']),
      type: type,
      level: (m['level'] as String?) ?? level,
      trial: m['freeTrialInfo'] != null,
      code: _asInt(m['code']),
    );
  }

  /// 按音质档位取址：先请求目标档位，失败再降一档兜底；回包会自动按账号权益降档。
  static Future<NeteaseUrlResult> bestURL(
    Song song,
    AudioQuality quality, {
    required String cookie,
  }) async {
    attemptLog = '';
    final target = quality.neteaseLevel;
    final fallbacks = switch (quality) {
      AudioQuality.hires => const ['jymaster', 'hires', 'lossless'],
      AudioQuality.flac => const ['lossless', 'exhigh'],
      AudioQuality.high => const ['exhigh', 'higher'],
      AudioQuality.standard => const ['standard', 'higher'],
    };
    final tried = <String>{};
    NeteaseUrlResult? last;
    for (var i = 0; i < fallbacks.length; i++) {
      final level = fallbacks[i];
      if (!tried.add(level)) continue;
      final r = await _fetchUrl(
        song,
        level,
        quality.neteaseEncodeType,
        cookie: cookie,
      );
      last = r;
      if (r.url != null && r.code == 200) {
        final kb = r.br > 10000 ? r.br ~/ 1000 : r.br;
        if (level != target) {
          attemptLog += '$target无 → $level${kb > 0 ? '(${kb}k)' : ''} ';
        }
        // 回包档位低于请求档位（例如未登录请求 hires 只给 exhigh），记进诊断。
        final returned = r.level;
        if (returned != level && returned.isNotEmpty) {
          attemptLog += '回包档位=$returned ';
        }
        return r;
      }
      attemptLog += '$level无地址(code=${r.code}) ';
    }
    return last ??
        NeteaseUrlResult(
          url: null, br: 0, type: '', level: target, trial: false, code: 0,
        );
  }

  // MARK: - 按歌名+歌手匹配（自动补档用）

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[\(（\[【].*?[\)）\]】]'), '')
      .replaceAll(RegExp(r'\s+'), '')
      .trim();

  static Future<Song?> matchSong(
    String name,
    String artist, {
    required String cookie,
  }) async {
    final list = await search('$name $artist', cookie: cookie);
    if (list.isEmpty) return null;
    final targetName = _norm(name);
    final artistTokens = artist
        .toLowerCase()
        .split(RegExp(r'[/、&,，\s]+'))
        .where((e) => e.trim().length >= 2)
        .map((e) => e.trim())
        .toList();
    Song? best;
    var bestScore = 0;
    for (final s in list.take(15)) {
      final cn = _norm(s.name);
      final ca = s.artist.toLowerCase();
      if (targetName.isEmpty || cn.isEmpty) continue;
      // 原曲不想要的翻唱/伴奏/铃声不参与匹配。
      final special = RegExp(r'伴奏|纯音乐|remix|dj|铃声|翻唱|cover');
      if (special.hasMatch(cn) && !special.hasMatch(targetName)) continue;
      var score = 0;
      if (cn == targetName) {
        score += 80;
      } else if (cn.contains(targetName) || targetName.contains(cn)) {
        score += 55;
      } else {
        continue;
      }
      if (artistTokens.isNotEmpty && artistTokens.any(ca.contains)) {
        score += 30;
      } else {
        score -= 20;
      }
      if (s.album.isNotEmpty) score += 1;
      if (score > bestScore) {
        bestScore = score;
        best = s;
      }
    }
    return bestScore >= 55 ? best : null;
  }

  // MARK: - 歌词

  static Future<List<LyricLine>> lyric(int id) async {
    final json = await _get(
      '/api/song/lyric',
      query: {'id': '$id', 'lv': '1', 'kv': '1', 'tv': '-1'},
    );
    final lrc = json?['lrc'] as Map<String, dynamic>?;
    final raw = (lrc?['lyric'] as String?) ?? '';
    if (raw.trim().isEmpty) return const [];
    return LyricParser.parse(raw);
  }

  // MARK: - 账号信息

  /// 读取账号资料；未登录/凭证失效时返回 null。
  static Future<Map<String, dynamic>?> account(String cookie) async {
    if (cookie.isEmpty) return null;
    final json = await _post('/api/nuser/account/get', const {}, cookie: cookie);
    if (json == null) return null;
    final profile = json['profile'];
    if (profile is! Map) return null;
    final account = json['account'];
    final p = Map<String, dynamic>.from(profile);
    final a = account is Map ? Map<String, dynamic>.from(account) : const <String, dynamic>{};
    final uid = _asInt(p['userId'] ?? a['id']);
    if (uid <= 0 && (p['nickname'] ?? '').toString().isEmpty) return null;
    return {
      'uid': uid,
      'nickname': (p['nickname'] ?? '').toString(),
      'avatar': (p['avatarUrl'] ?? '').toString(),
      'vipType': _asInt(p['vipType'] ?? a['vipType'] ?? a['viptype']),
    };
  }

  // MARK: - 扫码登录

  static Future<String?> qrUnikey() async {
    final json = await _post('/api/login/qrcode/unikey', {'type': '1'});
    final key = (json?['unikey'] as String?) ?? '';
    return key.isEmpty ? null : key;
  }

  /// 轮询扫码状态：code 800 过期 / 801 等待扫码 / 802 已扫码待确认 / 803 成功。
  static Future<({int code, String message, String cookie})> qrPoll(String key) async {
    try {
      final resp = await Http.client.post<String>(
        'https://music.163.com/api/login/qrcode/client/login',
        data: {'key': key, 'type': '1'},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          headers: _headers(''),
        ),
      );
      final map = Http.parseMap(resp.data ?? '');
      var code = _asInt(map?['code']);
      final msg = (map?['message'] ?? '').toString();
      var cookie = (map?['cookie'] as String?) ?? '';
      if (cookie.isEmpty) {
        final rawSc = resp.headers['set-cookie'];
        if (rawSc != null && rawSc.isNotEmpty) {
          final pairs = <String>[];
          for (final line in rawSc) {
            final first = line.split(';').first.trim();
            if (first.startsWith('MUSIC_U=') || first.startsWith('__csrf=')) {
              pairs.add(first);
            }
          }
          if (pairs.any((e) => e.startsWith('MUSIC_U='))) {
            cookie = pairs.join('; ');
          }
        }
      }
      return (code: code, message: msg, cookie: cookie);
    } catch (_) {
      return (code: 0, message: '', cookie: '');
    }
  }
}
