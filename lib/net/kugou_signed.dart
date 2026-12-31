import 'dart:async';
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

  /// 概念版（lite）登录 t1/t2 固定 AES 密钥，与概念版客户端及签到通道一致。
  static const String _liteT1Key = '5e4ef500e9597fe004bd09a46d8add98';
  static const String _liteT1Iv = '04bd09a46d8add98';
  static const String _liteT2Key = 'fd14b35e3f81af3817a20ae7adae7020';
  static const String _liteT2Iv = '17a20ae7adae7020';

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

  /// 最近一次 /v5/url 的错误码与服务端原文（31863 / 20018 / 20028 等）。
  static int lastErrorCode = 0;
  static String lastErrorMessage = '';

  /// 把服务端错误码翻译成用户能看懂的原因，空串表示没有已知错误。
  static String get lastFailReason => switch (lastErrorCode) {
        31863 => '该曲需要概念版会员权益，请登录签到领 VIP 的账号',
        20018 => '登录凭证与概念版通道不匹配，请用验证码重新登录',
        20028 => '触发酷狗风控验证，请稍后再试或重新登录',
        20006 => '签名校验失败，请检查设备指纹/时间',
        20010 => '歌单 ID 类型不匹配',
        0 => lastErrorMessage.isEmpty ? '' : lastErrorMessage,
        _ => lastErrorCode >= 30000
            ? '该曲服务端无可用音源（$lastErrorCode $lastErrorMessage）'
            : '取址失败（$lastErrorCode $lastErrorMessage）',
      };

  /// 诊断日志里用的简短原因。
  static String _shortFailReason() => switch (lastErrorCode) {
        31863 => '无试听片段',
        20018 => '凭证平台不匹配',
        20028 => '风控拦截',
        20006 => '签名失败',
        0 => '无地址',
        _ => '错误$lastErrorCode',
      };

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

  /// 是否已保存真实登录凭证（不含种子兜底）。用于取址降档时切换账号凭证重试。
  static bool get hasUserAuth {
    final t = Prefs.getString('kugouToken');
    final uid = Prefs.getInt('kugouUserid');
    return t.isNotEmpty && uid != 0;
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

  // MARK: - 云业务接口通道（概念版 / 标准版）

  /// 云歌单、云端「我喜欢」、听歌历史等业务接口使用的签名通道。
  ///
  /// v2404 起登录统一走概念版（appid=3116 / liteSalt），token 按登录平台签发；
  /// 若仍用标准版（appid=1005 / stdSalt）调云接口，服务端回 20017「凭证平台不匹配」，
  /// 表现为登录后拉不到云端歌单与收藏、本地加歌也写不进云端。
  /// 这里默认跟随登录通道（概念版），遇到 20017 / 20018 / 20006 自动换另一通道重试一次，
  /// 哪条通道成功就记住哪条，避免账号登录方式变化后再次静默失效。
  static const String _kCloudLite = 'kugouCloudLite';

  static bool get cloudLite => Prefs.getBool(_kCloudLite, true);

  static String cloudNote = '';

  static Future<Map<String, dynamic>?> sendCloud({
    required String path,
    Map<String, String> params = const {},
    Map<String, dynamic>? body,
    String method = 'POST',
    String? base,
  }) async {
    var lite = cloudLite;
    Map<String, dynamic>? last;
    for (var attempt = 0; attempt < 2; attempt++) {
      final spec = request(
        path: path,
        params: params,
        body: body,
        method: method,
        useLite: lite,
        base: base,
      );
      final json = await _cloudSend(spec);
      if (json != null) {
        last = json;
        final st = _asInt(json['status']);
        final ec = _asInt(json['error_code']) != 0
            ? _asInt(json['error_code'])
            : _asInt(json['errcode']);
        final ok = st == 1 || ec == 0;
        if (ok) {
          if (lite != cloudLite) {
            Prefs.putBool(_kCloudLite, lite);
          }
          cloudNote = '${lite ? '概念版' : '标准版'}通道 ok';
          return json;
        }
        cloudNote = '${lite ? '概念版' : '标准版'}通道 status=$st code=$ec';
        final retryable = ec == 20017 || ec == 20018 || ec == 20006;
        if (!retryable) return json;
      } else {
        cloudNote = '${lite ? '概念版' : '标准版'}通道无回包';
      }
      lite = !lite;
    }
    return last;
  }

  static Future<Map<String, dynamic>?> _cloudSend(RequestSpec? spec) {
    final completer = Completer<Map<String, dynamic>?>();
    send(spec, (json) => completer.complete(json));
    return completer.future;
  }

  /// 概念版验证码登录的 key：md5(3116 + liteSalt + 11440 + 毫秒时间戳)。
  static String conceptLoginKey(int dateMs) =>
      md5('3116${liteSalt}11440$dateMs');

  /// 概念版登录 t1 / t2 字段（AES-CBC/PKCS7，hex 输出）。
  static String conceptLoginT1(int dateMs) =>
      KugouCrypto.aesEncryptFixed('|$dateMs', _liteT1Key, _liteT1Iv) ?? '';

  static String conceptLoginT2(int dateMs) => KugouCrypto.aesEncryptFixed(
        '$uuid|0f607264fc6318a92b9e13c65db7cd3c|$mac|$dev|$dateMs',
        _liteT2Key,
        _liteT2Iv,
      ) ?? '';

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

    // seedAuth=true 时用设备种子凭证，false 时用已登录的概念版账号凭证。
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
    bool freePart = false,
    int albumAudioId = 0,
    bool useUserAuth = false,
    required SongUrlCB completion,
  }) {
    // 取址全程固定走概念版 lite 通道（appid=3116 / liteSalt / liteKeySalt），
    // 与每日签到领 VIP 的概念版账号体系、以及种子凭证同属一套；
    // 已登录时带账号自己的概念版 token，未登录或凭证不匹配时回退种子凭证。
    final effUserAuth = useUserAuth && hasUserAuth;

    final params = <String, String>{
      'album_id': '0',
      'area_code': '1',
      'hash': hash.toLowerCase(),
      'ssa_flag': 'is_fromtrack',
      'version': '11430',
      'page_id': '967177915',
      'quality': quality,
      'album_audio_id': albumAudioId.toString(),
      'behavior': 'play',
      'pid': '411',
      'cmd': '26',
      'pidversion': '3001',
      // 之前写死 '1' 导致 freePart 形参失效；服务端已不再为 VIP 曲提供
      // free part 片段（31863 no free part info），免费曲 IsFreePart=0 即可正常取址。
      'IsFreePart': freePart ? '1' : '0',
      'ppage_id': '356753938,823673182,967485191',
      'cdnBackup': '1',
      'module': '',
      'clientver': '11430',
    };
    final spec = request(
      path: '/v5/url',
      params: params,
      useLite: true,
      hashForKey: hash,
      seedAuth: !effUserAuth,
    );
    spec?.headers['x-router'] = 'trackercdn.kugou.com';

    send(spec, (json) {
      final st = _asInt(json?['status']);
      lastFailStatus = st;
      lastErrorCode = _asInt(json?['error_code']) != 0
          ? _asInt(json?['error_code'])
          : _asInt(json?['errcode']);
      lastErrorMessage = ((json?['error'] as String?) ??
          (json?['errmsg'] as String?) ??
          '').toString();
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
    lastErrorCode = 0;
    lastErrorMessage = '';
    // 已登录时优先用账号自己的凭证 + 匹配平台取址；失败再回退匿名种子链路。
    final startWithUserAuth = hasUserAuth;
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
        {int attempt = 0, bool userAuth = false, bool switchedAuth = false}) {
      if (done) return;
      songURL(tierHash, tierQuality, freePart: free, albumAudioId: aid,
          useUserAuth: userAuth,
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
        // 20028 风控、31863 无试听片段：与档位无关，继续下探只会白转圈，直接结束。
        if (lastErrorCode == 20028 || lastErrorCode == 31863) {
          attemptLog += '${_shortFailReason()} ';
          then();
          return;
        }
        // 20018：用户凭证非概念版签发（旧版标准版/网页扫码登录所得），
        // 同档重试无意义，立即切回种子凭证，保证免费曲仍能正常播放。
        if (userAuth && lastErrorCode == 20018 && !switchedAuth) {
          attemptLog += '凭证非概念版 ';
          run(tierHash, tierQuality, free, aid, then,
              attempt: 0, userAuth: false, switchedAuth: true);
          return;
        }
        // 同档失败 / 被降档都重试一次（260ms 退避）：
        // 以前只在“无地址”时重试，服务端偶发把 high 降成 128k mp3 就直接掉到下一档，
        // 同一首这次 Hi-Res、下次 320k，听感就是“音源会降级”。
        if (attempt == 0) {
          Future<void>.delayed(const Duration(milliseconds: 260), () {
            if (done) return;
            run(tierHash, tierQuality, free, aid, then,
                attempt: 1, userAuth: userAuth, switchedAuth: switchedAuth);
          });
          return;
        }
        // 同档两次仍失败且已登录、尚未换过凭证：切另一套凭证（用户 token ↔ 匿名种子）再试一轮，
        // 覆盖“账号无权益但免费曲可播”和“种子失效但账号有权益”两种情况。
        if (!switchedAuth && hasUserAuth) {
          run(tierHash, tierQuality, free, aid, then,
              attempt: 0, userAuth: !userAuth, switchedAuth: true);
          return;
        }
        // 记录失败/降档的档位，播放页诊断直接读 attemptLog。
        attemptLog += url == null
            ? '$tierQuality无(${_shortFailReason()}) '
            : '$tierQuality被降成${isMp3 ? "MP3" : "FLAC"}${kb > 0 ? "${kb}k" : ""} ';
        then();
      });
    }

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
      // 普通档不传 IsFreePart=1（只有最后的 previewURL 才请求试听片段）。
      const free = false;
      final aid = albumAudioId;

      void stepPreview() {
        if (done) return;
        previewURL(hash, (url) {
          if (done) return;
          if (url != null) {
            finish(url, 0, 'MP3');
          } else {
            attemptLog += lastErrorCode == 31863
                ? '无试听片段 '
                : (lastFailProcess.contains('buy') ? '数字专辑需购买 ' : '无地址 ');
            webFallback();
          }
        });
      }

      void step128() {
        if (done) return;
        run(hash, '128', free, aid, stepPreview, userAuth: startWithUserAuth);
      }

      void step320() {
        if (done) return;
        if (target == AudioQuality.standard) {
          step128();
          return;
        }
        run(hash, '320', free, aid, step128, userAuth: startWithUserAuth);
      }

      void stepFlac() {
        if (done) return;
        if (!target.wantsLossless) {
          step320();
          return;
        }
        final f = (flacHash != null && flacHash!.isNotEmpty) ? flacHash! : '';
        if (f.isEmpty || f.toLowerCase() == hash.toLowerCase()) {
          run(hash, 'flac', false, aid, step320, userAuth: startWithUserAuth);
          return;
        }
        // 搜索结果单独给了 flac hash，先试它，失败再回原始 hash 猜同一档。
        run(f, 'flac', false, aid, () {
          if (done) return;
          run(hash, 'flac', false, aid, step320, userAuth: startWithUserAuth);
        }, userAuth: startWithUserAuth);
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
          run(hash, 'high', false, aid, stepFlac, userAuth: startWithUserAuth);
          return;
        }
        run(h, 'high', false, aid, () {
          if (done) return;
          run(hash, 'high', false, aid, stepFlac, userAuth: startWithUserAuth);
        }, userAuth: startWithUserAuth);
      }

      stepHigh();
    }

    appChain();
  }
}
