import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import '../models/audio_quality.dart';
import 'http_client.dart';
import 'kugou_crypto.dart';
import 'prefs.dart';

/// 请求构造产物，对齐安卓 `KugouSigned.RequestSpec`。
class RequestSpec {
  final String url;
  final String method;
  final Map<String, String> headers;
  final Map<String, String> queryParams;
  final String? body;

  const RequestSpec({
    required this.url,
    required this.method,
    required this.headers,
    required this.queryParams,
    this.body,
  });
}

/// 酷狗签名直连：signature = md5(盐 + 排序后 k=v 串 [+ body] + 盐)。
/// 对齐安卓 `net/KugouSigned.kt`，纯 Dart 实现。
class KugouSigned {
  static const String stdSalt = 'OIlwieks28dk2k092lksi2UIkp';
  static const String liteSalt = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
  static const String liteSaltPublic = liteSalt;
  static const String keySalt = '57ae12eb6890223e355ccfcb74edf70d';
  static const String liteKeySalt = '185672dd44712f60bb1736df5a377e82';
  static const String webSalt = 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt';
  static const String gateway = 'https://gateway.kugou.com';
  static const int appid = 1005;
  static const int clientver = 20489;

  // 已被服务端放行的设备指纹与会话种子，复测阶段直接复用。
  static const String _uuid = 'ccee62fe-6359-dbc7-f5d3-19adc8e2bfed';
  static const String _mid = '222478160497362064137037891122236988049';
  static const String _dev = 'CG8F9X8CBN';
  static const String _mac = '02:00:00:00:00:00';
  static const String _webgl = '10599404703656929351';
  static const String _dfid = '4wyhhk3vuic60deulr1yrdnk';
  static const String _seedToken =
      '30a34c979707c51d5371e4593021b51bfeb11c24a2100399a84e00592034c8e6';
  static const int _seedUserid = 1496261100;
  static const String _t1 =
      'c1bed47d90ab695818803400ddf11443ee2762c469ddbd90882f17c9ac36a925d1a283eeaff31a1b821dcf97fcc287a8fe6ea22915809c70924c9f7903b3a6c3990f69c79f50b8862b7d8f359bd1cc67';

  // MARK: - 诊断字段
  static String lastRaw = '';
  static Map<String, String> lastHeaders = {};
  static int lastFailStatus = -1;
  static String attemptLog = '';
  static String lastFailProcess = '';
  static bool lastIsPreview = false;

  /// 服务端**实际**给了哪一档：回包 `hash` 字段。
  ///
  /// `/v5/url` 会按曲目族解析请求的 quality，可能给高一档也可能降档，
  /// 唯一可信的判据是回包 hash 与手里 hash_high / hash_flac / hash_320 的比对。
  static String lastServedHash = '';

  /// 本次回包里的全部候选地址（url + backupUrl，去重保序）。
  /// 首个 CDN 出错时播放侧按这个列表换下一个，不再一条不通就整首播不了。
  static List<String> lastCandidates = [];
  static int lastServedBytes = 0;

  // MARK: - 指纹 / 会话种子

  static String get guid => _uuid;
  static String get mid => _mid;
  static String get uuid => _uuid;
  static String get webgl => _webgl;
  static String get mac => _mac;
  static String get dev => _dev;
  static String get dfid => _dfid;

  static String get token {
    final saved = Prefs.getString('kugouToken');
    return saved.isEmpty ? _seedToken : saved;
  }

  static String get t1 => _t1;

  static int get userid {
    final saved = Prefs.getInt('kugouUserid');
    return saved != 0 ? saved : _seedUserid;
  }

  /// 网页端 mid：32 位小写 hex，与 App 十进制 mid 不是一套。
  static String get webMid {
    final saved = Prefs.getString('kugouWebMid');
    if (saved.isNotEmpty) return saved;
    const chars = '0123456789abcdef';
    final r = Random.secure();
    final made = List.generate(32, (_) => chars[r.nextInt(chars.length)]).join();
    Prefs.putString('kugouWebMid', made);
    return made;
  }

  // MARK: - 摘要 / 签名

  static String md5(String s) => KugouCrypto.md5Hex(s);

  static String _signature(Map<String, String> params, String salt) {
    final keys = params.keys.toList()..sort();
    final joined = keys.map((k) => '$k=${params[k] ?? ''}').join();
    return md5(salt + joined + salt);
  }

  /// 扫码登录用 webSalt 签名。
  static String webSignature(Map<String, String> params) =>
      _signature(params, webSalt);

  // MARK: - 请求构造

  static RequestSpec? request({
    required String path,
    Map<String, String> params = const {},
    Map<String, dynamic>? body,
    String? rawBody,
    String method = 'GET',
    bool useLite = false,
    String? base,
    String? hashForKey,
    bool notSign = false,
    bool bareAuth = false,
    bool seedAuth = false,
  }) {
    final salt = useLite ? liteSalt : stdSalt;
    final appidValue = useLite ? 3116 : appid;
    final clientverValue = useLite ? 11440 : clientver;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    // 取址链路固定复用种子凭证，不看登录账号、不带任何权益声明；
    // 登录账号仅用于收藏等业务接口。
    final effToken = seedAuth ? _seedToken : token;
    final effUserid = seedAuth ? _seedUserid : userid;

    final mutableParams = <String, String>{
      'dfid': dfid,
      'mid': mid,
      'uuid': uuid,
      'appid': appidValue.toString(),
      'clientver': clientverValue.toString(),
      'clienttime': now.toString(),
    };

    if (!bareAuth) {
      if (effToken.isNotEmpty) mutableParams['token'] = effToken;
      if (effUserid != 0) mutableParams['userid'] = effUserid.toString();
    }

    if (hashForKey != null) {
      final saltForKey = useLite ? liteKeySalt : keySalt;
      mutableParams['key'] = md5(hashForKey.toLowerCase() +
          saltForKey +
          appidValue.toString() +
          mid +
          effUserid.toString());
    }

    mutableParams.addAll(params);

    final bodyString = rawBody ?? (body != null ? jsonEncode(body) : '');

    if (!notSign) {
      if (bodyString.isEmpty) {
        mutableParams['signature'] = _signature(mutableParams, salt);
      } else {
        final keys = mutableParams.keys.toList()..sort();
        final joined = keys.map((k) => '$k=${mutableParams[k] ?? ''}').join();
        mutableParams['signature'] = md5(salt + joined + bodyString + salt);
      }
    }

    final httpUrl = (base ?? gateway) + path;

    final headers = <String, String>{
      'User-Agent': 'Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi',
      'dfid': dfid,
      'mid': mid,
      'clienttime': now.toString(),
      'kg-rc': '1',
      'kg-thash': '5d816a0',
      'kg-rec': '1',
      'kg-rf': 'B9EDA08A64250DEFFBCADDEE00F8F25F',
    };

    final authParts = <String>[];
    if (!bareAuth) {
      if (effToken.isNotEmpty) authParts.add('token=$effToken');
      if (effUserid != 0) authParts.add('userid=$effUserid');
      if (t1.isNotEmpty) authParts.add('t1=$t1');
    }
    authParts
      ..add('dfid=$dfid')
      ..add('uuid=$uuid')
      ..add('KUGOU_API_MID=$mid')
      ..add('KUGOU_API_GUID=$guid')
      ..add('KUGOU_API_DEV=$dev')
      ..add('KUGOU_API_MAC=$mac')
      ..add('KUGOU_API_WEBGL=$webgl')
      ..add('KUGOU_API_PLATFORM=${useLite ? "lite" : "android"}');
    final auth = authParts.join(';');
    headers['Cookie'] = auth;
    headers['Authorization'] = auth;

    if (bodyString.isNotEmpty) {
      headers['Content-Type'] = 'application/json; charset=utf-8';
    }

    return RequestSpec(
      url: httpUrl,
      method: method.toUpperCase(),
      headers: headers,
      queryParams: mutableParams,
      body: bodyString.isEmpty ? null : bodyString,
    );
  }

  // MARK: - 回包解析辅助

  static List<String> strList(dynamic any) {
    if (any == null) return const [];
    if (any is String) return any.isEmpty ? const [] : [any];
    if (any is List) {
      return any.whereType<String>().where((e) => e.isNotEmpty).toList();
    }
    return const [];
  }

  /// 发送请求并把 JSON 响应解析为 `Map<String, dynamic>?`。
  static Future<void> send(
      RequestSpec? spec, void Function(Map<String, dynamic>?) completion) async {
    if (spec == null) {
      lastRaw = '请求构造失败';
      completion(null);
      return;
    }
    try {
      final resp = await Http.client.request<dynamic>(
        spec.url,
        data: spec.body,
        queryParameters: spec.queryParams,
        options: Options(
          method: spec.method,
          headers: spec.headers,
          responseType: ResponseType.plain,
        ),
      );
      final text = resp.data?.toString() ?? '';
      lastHeaders = {};
      resp.headers.map.forEach((k, v) {
        if (v.isNotEmpty) lastHeaders[k] = v.first;
      });
      var parsed = Http.parseMap(text);
      lastRaw = 'HTTP ${resp.statusCode} ${spec.url}';
      if (text.isNotEmpty) {
        final cut = text.length < 100 ? text.length : 100;
        lastRaw += ' ${text.substring(0, cut)}';
      }
      completion(parsed);
    } catch (e) {
      lastRaw = 'HTTP -1 ${spec.url} err $e';
      completion(null);
    }
  }

  // MARK: - 回包数值辅助

  static int _asInt(dynamic v) {
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  // MARK: - 取址端点

  /// /v5/url：拿酷狗官方直链。
  static void songURL(
    String hash,
    String quality, {
    bool lite = true,
    bool freePart = false,
    int albumAudioId = 0,
    required SongUrlCB completion,
  }) {
    final params = <String, String>{
      'album_id': '0',
      'area_code': '1',
      'hash': hash.toLowerCase(),
      'ssa_flag': 'is_fromtrack',
      'version': '11430',
      'page_id': lite ? '967177915' : '151369488',
      'quality': quality,
      'album_audio_id': albumAudioId.toString(),
      'behavior': 'play',
      'pid': lite ? '411' : '2',
      'cmd': '26',
      'pidversion': '3001',
      'IsFreePart': '1',
      'ppage_id': lite
          ? '356753938,823673182,967485191'
          : '463467626,350369493,788954147',
      'cdnBackup': '1',
      'module': '',
      'clientver': '11430',
    };
    final spec = request(
      path: '/v5/url',
      params: params,
      useLite: lite,
      hashForKey: hash,
      seedAuth: true,
    );
    spec?.headers['x-router'] = 'trackercdn.kugou.com';

    send(spec, (json) {
      final st = _asInt(json?['status']);
      lastFailStatus = st;
      lastServedHash = ((json?['hash'] as String?) ?? '').toUpperCase();
      lastServedBytes = _asInt(json?['fileSize']);
      final fp = (json?['fail_process'] as List?)?.whereType<String>().join('+') ?? '';
      lastFailProcess = fp;

      final rawCandidates = strList(json?['url']) +
          strList(json?['backupUrl']) +
          strList(json?['backup_url']);
      // 保序去重：首个可用地址交给播放器，其余留着换 CDN
      final candidates = <String>[];
      for (final c in rawCandidates) {
        if (c.isNotEmpty && !candidates.contains(c)) candidates.add(c);
      }
      lastCandidates = candidates;
      final first = candidates.isEmpty ? null : candidates.first;
      if (first == null || first.isEmpty) {
        completion(null, 0, '');
        return;
      }
      // 只认回包里的真实码率：服务端偶尔回 0，这种情况宁可界面上不显示 kbps，
      // 也不要按请求档位伪造一个（伪造值会让“降档”判断和音质标签全部失真）。
      final br = _asInt(json?['bitRate']);
      final ext = (json?['extName'] as String?) ?? 'mp3';
      final kb = br > 10000 ? br ~/ 1000 : br;
      if (quality != '128' && kb > 0 && kb <= 128) lastIsPreview = true;
      completion(first, br, ext.toUpperCase());
    });
  }


  /// 快捷取 320 直链。
  static void quickURL(String hash, void Function(String?) completion) {
    songURL(hash, '320', completion: (url, br, type) => completion(url));
  }

  /// 兜底：官方 60 秒试听片段。
  static void previewURL(String hash, void Function(String?) completion) {
    songURL(hash, '128', freePart: true, completion: (url, br, type) {
      if (url != null) {
        lastIsPreview = true;
        attemptLog += '试听60s ';
        completion(url);
        return;
      }
      // 不再查权益 / offset hash：拿不到试听就直接交给网页兜底。
      completion(null);
    });
  }

  /// 网页通道兜底：wwwapi play/getdata。
  static void webPlayURL(
    String hash,
    String albumId,
    void Function(String? link, int br, String type, bool isPreview) completion,
  ) async {
    if (token.isEmpty || userid == 0) {
      completion(null, 0, '', false);
      return;
    }
    final cleanAid = albumId.replaceAll(RegExp(r'[^0-9]'), '');
    final query = <String, String>{
      'r': 'play/getdata',
      'hash': hash.toUpperCase(),
      'album_id': cleanAid.isEmpty ? '0' : cleanAid,
      'mid': webMid,
      'platid': '4',
      'appid': '1014',
      'dfid': dfid,
      'clientver': '2000',
    };
    try {
      final resp = await Http.client.request<dynamic>(
        'https://wwwapi.kugou.com/yy/index.php',
        queryParameters: query,
        options: Options(
          method: 'GET',
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Safari/537.36',
            'Referer': 'https://www.kugou.com/',
            'Cookie':
                'kg_mid=$webMid; kg_dfid=$dfid; kg_dfid_collect=$dfid; KuGou=KugouMusic; token=$token; userid=$userid',
          },
          responseType: ResponseType.plain,
        ),
      );
      final text = resp.data?.toString() ?? '';
      final d = Http.parseMap(text)?['data'];
      final data = d is Map<String, dynamic> ? d : null;
      if (data == null) {
        completion(null, 0, '', false);
        return;
      }
      final br = _asInt(data['bitrate']);
      final ext = ((data['ext_name'] as String?) ?? 'mp3').toLowerCase();
      final type = ext == 'flac' ? 'FLAC' : 'MP3';
      final urls = [data['play_url'], data['play_backup_url']]
          .whereType<String>()
          .where((e) => e.startsWith('http'))
          .toList();
      if (urls.isNotEmpty) {
        completion(urls.first, br, type, false);
      } else {
        completion(null, 0, '', false);
      }
    } catch (_) {
      completion(null, 0, '', false);
    }
  }

  /// 主降级链：high(Hi-Res) → flac → 320 → 128 → 试听 → 网页兜底。
  /// 全程只认 hash + quality，不查权益、不带 vip 声明。
  ///
  /// [hiresHash] 是 `audio_info.hash_high`（24bit 那一路的 hash），有就先用它请求
  /// `quality=high`；实测把 320/128 的 hash 配 `quality=high` 服务端也能按曲目族
  /// 解析到 24bit，所以它只是让请求更明确，不是必需项。
  static void bestURL(
    String hash, {
    String? flacHash,
    String? hiresHash,
    AudioQuality target = AudioQuality.hires,
    String albumId = '',
    int albumAudioId = 0,
    required SongUrlCB completion,
  }) {
    attemptLog = '';
    lastIsPreview = false;
    lastFailStatus = -1;
    lastFailProcess = '';
    lastRaw = '';
    lastServedHash = '';
    lastServedBytes = 0;
    lastCandidates = [];
    var done = false;

    void finish(String? url, int br, String type) {
      if (done) return;
      done = true;
      if (url == null) {
        completion(null, 0, '');
      } else {
        completion(url, br, type);
      }
    }

    void run(String tierHash, String tierQuality, bool free, int aid, void Function() then,
        {int attempt = 0}) {
      if (done) return;
      songURL(tierHash, tierQuality, lite: true, freePart: free, albumAudioId: aid,
          completion: (url, br, type) {
        if (done) return;
        final kb = br > 10000 ? br ~/ 1000 : br;
        final t = type.toUpperCase();
        final isMp3 = t.contains('MP3') || t.contains('AAC') || t.contains('M4A');
        // 降档判定看回包格式，不看码率：flac/high 档只该回 FLAC，回 MP3 就是被降了
        // （实测有曲子 quality=high 直接回 128k mp3）；320 档回 300k 以下才算降。
        // 码率不能参与判定：24bit 文件可以只有 796kbps，16bit 却有 1411kbps。
        final degraded = switch (tierQuality) {
          '128' => false,
          '320' => kb > 0 && kb < 300,
          _ => isMp3,
        };
        if (url != null && !degraded) {
          done = true;
          completion(url, br, type);
          return;
        }
        // 两种失败要分开对待：
        // ① url == null：多半是网络抖/超时，同一档静默重试一次（260ms 退避）值得；
        // ② 回包正常但被降档：服务端就是没有这一档（实测无 24bit 母带的曲子
        //    quality=high 稳定回 320k MP3），重试只会白等一次并拖慢起播，直接下探。
        if (url == null && attempt == 0) {
          Future<void>.delayed(const Duration(milliseconds: 260), () {
            if (done) return;
            run(tierHash, tierQuality, free, aid, then, attempt: 1);
          });
          return;
        }
        // 记录失败/降档的档位，播放页诊断直接读 attemptLog。
        attemptLog += url == null
            ? (attempt == 0 ? '$tierQuality无 ' : '$tierQuality重试后无 ')
            : '$tierQuality无该档·回${isMp3 ? "MP3" : "FLAC"}${kb > 0 ? "${kb}k" : ""} ';
        then();
      });
    }

    final free = token.isEmpty;

    void webFallback() {
      if (done) return;
      if (token.isEmpty || albumId.isEmpty) {
        finish(null, 0, '');
        return;
      }
      webPlayURL(hash, albumId, (link, br, type, _) {
        if (done) return;
        if (link != null && link.isNotEmpty) {
          lastIsPreview = true;
          finish(link, br, type);
        } else {
          finish(null, 0, '');
        }
      });
    }

    void appChain() {
      if (done) return;
      // 取址不再调 get_res_privilege：那一步只会多一次请求、还会把档位锁在权益返回的
      // hash 上（没返回 high/flac 就直接跳过最高档）。这里直接用原始 hash + quality
      // 逐档下探：Hi-Res → FLAC → 320 → 128 → 试听 → 网页兜底。
      final aid = albumAudioId;

      void stepPreview() {
        if (done) return;
        previewURL(hash, (url) {
          if (done) return;
          if (url != null) {
            finish(url, 0, 'MP3');
          } else {
            attemptLog += lastFailProcess.contains('buy') ? '数字专辑需购买 ' : '无地址 ';
            webFallback();
          }
        });
      }

      void step128() {
        if (done) return;
        run(hash, '128', free, aid, stepPreview);
      }

      void step320() {
        if (done) return;
        if (target == AudioQuality.standard) {
          step128();
          return;
        }
        run(hash, '320', free, aid, step128);
      }

      void stepFlac() {
        if (done) return;
        if (!target.wantsLossless) {
          step320();
          return;
        }
        final f = (flacHash != null && flacHash!.isNotEmpty) ? flacHash! : '';
        if (f.isEmpty || f.toLowerCase() == hash.toLowerCase()) {
          run(hash, 'flac', false, aid, step320);
          return;
        }
        // 搜索结果单独给了 flac hash，先试它，失败再回原始 hash 猜同一档。
        run(f, 'flac', false, aid, () {
          if (done) return;
          run(hash, 'flac', false, aid, step320);
        });
      }

      void stepHigh() {
        if (done) return;
        if (target != AudioQuality.hires) {
          stepFlac();
          return;
        }
        // 先用手里的 Hi-Res hash（榜单接口的 audio_info.hash_high）请求 high 档；
        // 没有再退回主 hash——服务端会按曲目族自己解析，不必手里有 24bit 的 hash。
        final h = (hiresHash ?? '').trim();
        if (h.isEmpty || h.toLowerCase() == hash.toLowerCase()) {
          run(hash, 'high', false, aid, stepFlac);
          return;
        }
        run(h, 'high', false, aid, () {
          if (done) return;
          run(hash, 'high', false, aid, stepFlac);
        });
      }

      stepHigh();
    }

    appChain();
  }
}
