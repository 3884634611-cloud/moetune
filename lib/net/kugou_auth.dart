import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'kugou_crypto.dart';
import 'kugou_signed.dart';
import 'prefs.dart';
import 'risk_fingerprint.dart';

/// 酷狗账号网关，对齐安卓 `net/KugouAuth.kt` 主链：
/// 验证码发码 / 验证码登录 / 密码登录 / 会话兑换（lite→std 兜底）/ 资料 / 等级时长。
/// 登录态写入 Prefs，覆盖 KugouSigned 的设备种子凭证。
/// 风控滑块提交与扫码轮询已在本类内补齐；TCaptcha WebView 桥接留真机联调。
class KugouAuth {
  KugouAuth._();

  // MARK: - 账号状态（UI 后续包 ChangeNotifier 观察）

  static bool loggedIn = false;
  static String useridText = '';
  static String nickname = '';
  static String avatar = '';
  static String message = '尚未登录';

  static String listenText = '—';
  static String levelText = '—';

  // MARK: - 风控诊断（滑块链路接入前先占位）

  static String riskDetail = '';
  static String lastEventId = '';
  static int verifyType = 0;
  static String verifyTxAppId = '';
  static bool needsCaptcha = false;
  static String verifyRaw = '';
  static String retryNotice = '';
  static String prefillMobile = '';

  /// 静态字段回填后通知 UI 重建（风控/扫码为异步链路）。
  /// 多播订阅：主页与登录页可同时监听，互不覆盖；dispose 时务必移除。
  static final List<void Function()> _listeners = [];

  static void addListener(void Function() cb) {
    if (!_listeners.contains(cb)) _listeners.add(cb);
  }

  static void removeListener(void Function() cb) {
    _listeners.remove(cb);
  }

  static void _notify() {
    for (final cb in List.of(_listeners)) {
      cb();
    }
  }

  // MARK: - 风控/扫码内部缓存

  static bool _riskFlowActive = false;
  static bool _verifyRetried = false;
  static String _retryKind = '';
  static String _retryMobile = '';
  static String _retryCode = '';
  static String _retryAccount = '';
  static String _retryPassword = '';
  static String _qrKey = '';
  static String qrTip = '';
  static String qrUrl = '';
  static int _pollCount = 0;
  static Timer? _pollTimer;

  // MARK: - 初始化 / 落库 / 退出

  static void init() {
    final uid = Prefs.getInt('kugouUserid');
    final token = Prefs.getString('kugouToken');
    loggedIn = uid != 0 && token.isNotEmpty;
    useridText = uid != 0 ? uid.toString() : '';
    if (loggedIn) {
      refreshProfile();
      loadGrade();
    }
  }

  static void persist(String token, int userid) {
    Prefs.putString('kugouToken', token);
    Prefs.putInt('kugouUserid', userid);
    // 会员凭证（vip_token / vip_type）已整体移除：取址与播放全程不声明任何权益。
    loggedIn = token.isNotEmpty;
    useridText = userid.toString();
    message = '已登录 · UID $userid';
    refreshProfile();
    loadGrade();
    _notify();
  }

  static void logout() {
    Prefs.remove('kugouToken');
    Prefs.remove('kugouUserid');
    Prefs.remove('kugouVipToken');
    Prefs.remove('kugouVipType');
    loggedIn = false;
    useridText = '';
    nickname = '';
    avatar = '';
    listenText = '—';
    levelText = '—';
    needsCaptcha = false;
    message = '已退出登录';
    Prefs.remove('favListId');
  }

  // MARK: - 辅助解析

  static int _optInt(Map<String, dynamic>? obj, String key) {
    if (obj == null) return 0;
    final v = obj[key];
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static String _optStr(Map<String, dynamic>? obj, String key) {
    if (obj == null) return '';
    final v = obj[key];
    if (v == null) return '';
    return v.toString();
  }

  static int _findInt(Map<String, dynamic>? obj, List<String> keys) {
    if (obj == null) return 0;
    for (final k in keys) {
      final v = obj[k];
      if (v is int) return v;
      if (v is double) return v.toInt();
      if (v is String) {
        final i = int.tryParse(v);
        if (i != null) return i;
      }
    }
    return 0;
  }

  static Future<Map<String, dynamic>?> _send(RequestSpec? spec) {
    final completer = Completer<Map<String, dynamic>?>();
    KugouSigned.send(spec, (json) => completer.complete(json));
    return completer.future;
  }

  // MARK: - 发验证码

  /// POST /v7/send_mobile_code。completion 返回提示文案。
  static Future<void> sendCode(
      String mobile, void Function(String tip) completion) async {
    final raw = '{"businessid":5,"mobile":"$mobile","plat":3}';
    final spec = KugouSigned.request(
      path: '/v7/send_mobile_code',
      params: const {},
      rawBody: raw,
      method: 'POST',
      base: 'http://login.user.kugou.com',
      bareAuth: true,
      useLite: true,
    );
    spec?.headers['Content-Type'] = 'application/json';

    final json = await _send(spec);
    var tip = '验证码请求已发出';
    if (json != null) {
      final status = _optInt(json, 'status');
      final errCode = _optInt(json, 'error_code');
      final msg = _optStr(json, 'data').isNotEmpty
          ? _optStr(json, 'data')
          : _optStr(json, 'error_msg');
      tip = status == 1 ? '验证码已发送，60 秒内有效' : '发送失败 $errCode：$msg';
    }
    riskDetail = _captureRisk(json, KugouSigned.lastRaw);
    message = tip;
    if (isRisk(json) && lastEventId.isNotEmpty) {
      _cacheRetry('sendCode', mobile: mobile);
      beginRiskFlow(lastEventId);
    }
    completion(tip);
  }

  // MARK: - 验证码登录

  static Future<void> loginByCode(
      String mobile, String code, void Function(String result) completion) async {
    final dateMs = DateTime.now().millisecondsSinceEpoch;
    final tempKey = KugouCrypto.randomKey(16);

    final paramsPlain = '{"mobile":"$mobile","code":"$code"}';
    final paramsHex = KugouCrypto.aesEncrypt(paramsPlain, tempKey);
    if (paramsHex == null) {
      completion('加密失败');
      return;
    }

    final masked = mobile.length >= 11
        ? '${mobile.substring(0, 2)}*****${mobile[10]}'
        : mobile;

    final pkPlain = '{"clienttime_ms":$dateMs,"key":"$tempKey"}';
    // 概念版（lite）登录用概念版 RSA 公钥，签发的概念版 token 才能用于
    // /v5/url 取址与每日签到领 VIP。
    final pk = KugouCrypto.rsaEncryptRaw(
        pkPlain, pem: KugouCrypto.litePublicPem);
    if (pk == null) {
      completion('RSA 加密失败');
      return;
    }

    final key = KugouSigned.conceptLoginKey(dateMs);
    final t1 = KugouSigned.conceptLoginT1(dateMs);
    final t2 = KugouSigned.conceptLoginT2(dateMs);

    final raw = '{"plat":1,"support_multi":1,"t1":"$t1","t2":"$t2",'
        '"clienttime_ms":$dateMs,"mobile":"$masked","key":"$key",'
        '"pk":"$pk","params":"$paramsHex",'
        '"dfid":"${KugouSigned.dfid}","dev":"${KugouSigned.dev}",'
        '"gitversion":"5f0b7c4"}';

    final spec = KugouSigned.request(
      path: '/v7/login_by_verifycode',
      params: const {},
      rawBody: raw,
      method: 'POST',
      base: 'https://loginserviceretry.kugou.com',
      bareAuth: true,
      useLite: true,
    );
    spec?.headers['Content-Type'] = 'application/json';
    spec?.headers['support-calm'] = '1';
    spec?.headers['User-Agent'] = 'Android16-1070-11440-130-0-LOGIN-wifi';

    final json = await _send(spec);
    String result;
    if (json == null) {
      result = '登录无响应';
    } else {
      final status = _optInt(json, 'status');
      final rawData = json['data'];
      final Map<String, dynamic>? data = rawData is Map<String, dynamic>
          ? rawData
          : null;
      if (status != 1 || data == null) {
        final err = _optInt(json, 'error_code');
        final msg = _optStr(json, 'data').isNotEmpty
            ? _optStr(json, 'data')
            : _optStr(json, 'error_msg');
        result = '登录失败 $err：$msg';
      } else {
        var token = _optStr(data, 'token');
        var uid = _optInt(data, 'userid');

        if (token.isEmpty) {
          final secu = _optStr(data, 'secu_params');
          if (secu.isNotEmpty) {
            final plain = KugouCrypto.aesDecrypt(secu, tempKey);
            if (plain != null && plain.isNotEmpty) {
              final obj = _parseJson(plain);
              if (obj != null) {
                if (token.isEmpty) token = _optStr(obj, 'token');
                if (uid == 0) uid = _optInt(obj, 'userid');
              }
            }
          }
        }

        if (token.isEmpty) {
          result = '登录成功但没拿到 token';
        } else {
          persist(token, uid);
          result = '登录成功，UID $uid';
        }
      }
    }
    riskDetail = _captureRisk(json, KugouSigned.lastRaw);
    message = result;
    if (isRisk(json) && lastEventId.isNotEmpty) {
      _cacheRetry('loginCode', mobile: mobile, code: code);
      beginRiskFlow(lastEventId);
    }
    completion(result);
  }

  // MARK: - 密码登录

  static Future<void> loginByPassword(String account, String password,
      void Function(String result) completion) async {
    if (account.isEmpty || password.isEmpty) {
      completion('账号和密码都要填');
      return;
    }
    final dateMs = DateTime.now().millisecondsSinceEpoch;
    final tempKey = KugouCrypto.randomKey(16);
    final paramsPlain = '{"pwd":"$password","code":"","clienttime_ms":$dateMs}';
    final paramsHex = KugouCrypto.aesEncrypt(paramsPlain, tempKey);
    if (paramsHex == null) {
      completion('加密失败');
      return;
    }
    final pkPlain = '{"clienttime_ms":$dateMs,"key":"$tempKey"}';
    final pk = KugouCrypto.rsaEncryptRaw(pkPlain);
    if (pk == null) {
      completion('RSA 加密失败');
      return;
    }
    // 官方 web 端硬编码指纹，原样照抄蓝本。
    const fixedT1 =
        '562a6f12a6e803453647d16a08f5f0c2ff7eee692cba2ab74cc4c8ab47fc467561a7c6b586ce7dc46a63613b246737c03a1dc8f8d162d8ce1d2c71893d19f1d4b797685a4c6d3d81341cbde65e488c4829a9b4d42ef2df470eb102979fa5adcdd9b4eecfea8b909ff7599abeb49867640f10c3c70fc444effca9d15db44a9a6c907731e2bb0f22cd9b3536380169995693e5f0e2424e3378097d3813186e3fe96bbe7023808a0981b4e2b6135a76faac';
    const fixedT2 =
        '31c4daf4cf480169ccea1cb7d4a209295865a9d2b788510301694db229b87807469ea0d41b4d4b9173c2151da7294aeebfc9738df154bbdf11a4e117bb5dff6a3af8ce5ce333e681c1f29a44038f27567d58992eb81283e080778ac77db1400fdf49b7cf7e26be2e5af4da7830cc3be4';
    final raw =
        '{"plat":1,"support_multi":1,"clienttime_ms":$dateMs,"t1":"$fixedT1","t2":"$fixedT2","t3":"MCwwLDAsMCwwLDAsMCwwLDA=","username":"$account","params":"$paramsHex","pk":"$pk"}';

    final spec = KugouSigned.request(
      path: '/v9/login_by_pwd',
      params: const {},
      rawBody: raw,
      method: 'POST',
      base: 'https://gateway.kugou.com',
      bareAuth: true,
    );
    spec?.headers['Content-Type'] = 'application/json';
    spec?.headers['x-router'] = 'login.user.kugou.com';
    spec?.headers['User-Agent'] = 'Android16-1070-11440-130-0-LOGIN-wifi';

    final json = await _send(spec);
    String result;
    if (json == null) {
      result = '登录无响应';
    } else {
      final status = _optInt(json, 'status');
      final rawData = json['data'];
      final Map<String, dynamic>? d = rawData is Map<String, dynamic>
          ? rawData
          : null;
      if (status != 1 || d == null) {
        final err = _optInt(json, 'error_code');
        final msg = _optStr(json, 'error_msg').isNotEmpty
            ? _optStr(json, 'error_msg')
            : _optStr(json, 'errmsg');
        result = '登录失败 $err：$msg';
      } else {
        var token = _optStr(d, 'token');
        var uid = _optInt(d, 'userid');
        final secu = _optStr(d, 'secu_params');
        if (secu.isNotEmpty) {
          final plain = KugouCrypto.aesDecrypt(secu, tempKey);
          if (plain != null && plain.isNotEmpty) {
            final obj = _parseJson(plain);
            if (obj != null) {
              if (token.isEmpty) token = _optStr(obj, 'token');
              if (uid == 0) uid = _optInt(obj, 'userid');
            }
          }
        }
        if (token.isEmpty) {
          result = '登录成功但没拿到 token';
        } else {
          persist(token, uid);
          result = '登录成功 UID $uid';
        }
      }
    }
    riskDetail = _captureRisk(json, KugouSigned.lastRaw);
    message = result;
    if (isRisk(json) && lastEventId.isNotEmpty) {
      _cacheRetry('loginPwd', account: account, password: password);
      beginRiskFlow(lastEventId);
    }
    completion(result);
  }

  // MARK: - 资料 / 等级时长

  /// 拉昵称头像，成功后再拉等级时长。
  static Future<void> refreshProfile() async {
    if (!loggedIn) return;
    final clienttime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final pkPlain = '{"token":"${KugouSigned.token}","clienttime":$clienttime}';
    final pk = KugouCrypto.rsaEncryptRaw(pkPlain) ?? '';
    final raw =
        '{"visit_time":$clienttime,"usertype":1,"p":"$pk","userid":${KugouSigned.userid}}';
    final spec = KugouSigned.request(
      path: '/v3/get_my_info',
      params: const {'plat': '1'},
      rawBody: raw,
      method: 'POST',
      base: 'https://usercenter.kugou.com',
    );
    spec?.headers['x-router'] = 'usercenter.kugou.com';
    try {
      final json = await _send(spec);
      final rawData = json?['data'];
      final Map<String, dynamic>? d = rawData is Map<String, dynamic>
          ? rawData
          : null;
      if (d != null) {
        nickname = (_optStr(d, 'nickname').isNotEmpty
            ? _optStr(d, 'nickname')
            : _optStr(d, 'user_name'));
        avatar = (_optStr(d, 'user_pic').isNotEmpty
            ? _optStr(d, 'user_pic')
            : _optStr(d, 'pic'));
      }
    } catch (_) {}
    _notify();
    loadGrade();
  }

  /// /v2/get_grade_info：累计听歌时长与等级（lite v2 协议，不签 signature）。
  static Future<void> loadGrade() async {
    if (!loggedIn) return;
    final clienttime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    const liteAppid = '3116';
    const liteClientver = '10597';
    final key = KugouCrypto.md5Hex(
        liteAppid + KugouSigned.liteSaltPublic + liteClientver + clienttime.toString());
    final plain =
        '{"clienttime":$clienttime,"userid":${KugouSigned.userid}}';
    final p = KugouCrypto.rsaEncryptRaw(plain, pem: KugouCrypto.litePublicPem) ?? '';
    final body = {
      'mid': KugouSigned.mid,
      'type': 1,
      'uuid': KugouSigned.uuid,
      'userid': KugouSigned.userid,
      'p': p,
      'appid': liteAppid,
      'clientver': liteClientver,
      'clienttime': clienttime,
      'key': key,
    };
    final spec = KugouSigned.request(
      path: '/v2/get_grade_info',
      params: const {'dfid': '-'},
      body: body,
      method: 'POST',
      base: 'http://userinfo.user.kugou.com',
      notSign: true,
      bareAuth: true,
    );
    spec?.headers['Content-Type'] = 'text/plain; charset=ISO-8859-1';
    spec?.headers['User-Agent'] =
        'Android15-1070-$liteClientver-201-0-get_user_grade_info-wifi';
    final rng = Random.secure();
    spec?.headers['KG-THash'] =
        rng.nextInt(0xfffffff).toRadixString(16).padLeft(7, '0');
    spec?.headers['KG-Rec'] = '1';
    spec?.headers['KG-RC'] = '1';

    final json = await _send(spec);
    final rawData = json?['data'];
    final Map<String, dynamic>? d = rawData is Map<String, dynamic>
        ? rawData
        : json;
    final sec = _findInt(d, const ['d_sec', 'listen_sec', 'total_sec']);
    final grade =
        _findInt(d, const ['p_grade', 'grade', 'user_grade', 'grade_num', 'level']);
    final hours = sec / 3600.0;
    listenText = sec > 0 ? '${hours.toStringAsFixed(1)} 小时' : '—';
    levelText = grade > 0 ? 'Lv.$grade' : '—';
    _notify();
  }

  // MARK: - 风控诊断（body 侧；响应头 eventid 待 send 扩展后补）

  static String _captureRisk(Map<String, dynamic>? json, String raw) {
    final code = _optInt(json, 'error_code') != 0
        ? _optInt(json, 'error_code')
        : _optInt(json, 'errcode');
    final status = json == null ? -1 : _optInt(json, 'status');
    final rawData = json?['data'];
    final Map<String, dynamic>? d = rawData is Map<String, dynamic>
        ? rawData
        : null;

    final fields = <String>[];
    void collect(Map<String, dynamic>? obj) {
      if (obj == null) return;
      obj.forEach((k, v) {
        final kl = k.toLowerCase();
        final hit = kl.startsWith('ssa') ||
            kl.startsWith('event') ||
            kl.contains('verify') ||
            kl.startsWith('txapp') ||
            const ['v_type', 'rtype', 'wasm', 'sid', 'edt'].contains(k);
        if (hit && v != null && '$v'.isNotEmpty) {
          final vs = '$v';
          final cut = vs.length > 32 ? vs.substring(0, 32) : vs;
          fields.add('$k=$cut');
        }
      });
    }

    collect(json);
    collect(d);

    String bodyEventOf() {
      for (final k in const ['ssaCode', 'ssa_code', 'eventid', 'eventId']) {
        final v = _optStr(json, k).isNotEmpty ? _optStr(json, k) : _optStr(d, k);
        if (v.isNotEmpty) return v;
      }
      return '';
    }

    final bodyEvent = bodyEventOf();
    final headEvent = KugouSigned.lastHeaders['SSA-CODE'] ??
        KugouSigned.lastHeaders['ssa-code'] ??
        '';
    lastEventId = bodyEvent.isNotEmpty ? bodyEvent : headEvent;

    final sb = StringBuffer('code=$code status=$status');
    for (final f in fields) {
      sb.write(' · $f');
    }
    if (headEvent.isNotEmpty) sb.write(' · SSA-CODE=${headEvent.length > 48 ? headEvent.substring(0, 48) : headEvent}');
    if (code == 20028 || status == 0) sb.write(' · 风控拦截');
    if (raw.isNotEmpty) {
      final cut = raw.replaceAll('\n', ' ');
      sb.write(' · raw=${cut.length > 110 ? cut.substring(0, 110) : cut}');
    }
    return sb.toString();
  }

  static Map<String, dynamic>? _parseJson(String text) {
    try {
      final v = jsonDecode(text);
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  // MARK: - 风控链路

  /// 命中风控：error_code=20028，或 status=0 且带 eventid。
  static bool isRisk(Map<String, dynamic>? json) {
    final rawData = json?['data'];
    final d = rawData is Map<String, dynamic> ? rawData : null;
    var code = _optInt(json, 'error_code');
    if (code == 0) code = _optInt(json, 'errcode');
    if (code == 0) code = _optInt(d, 'error_code');
    var status = json == null ? -1 : _optInt(json, 'status');
    if (status == -1) status = _optInt(d, 'status');
    return code == 20028 || (status == 0 && lastEventId.isNotEmpty);
  }

  static void _cacheRetry(String kind,
      {String mobile = '',
      String code = '',
      String account = '',
      String password = ''}) {
    _retryKind = kind;
    _retryMobile = mobile;
    _retryCode = code;
    _retryAccount = account;
    _retryPassword = password;
    if (mobile.isNotEmpty) prefillMobile = mobile;
    _verifyRetried = false;
  }

  /// 命中风控后的入口：先走网关静默校验拿 auth，再取验证信息。
  static void beginRiskFlow(String eventId) {
    if (_riskFlowActive || eventId.isEmpty) return;
    if (_verifyRetried) {
      verifyRaw += ' · 已自动重试一次仍被风控，不再拉起滑块';
      _notify();
      return;
    }
    _riskFlowActive = true;
    verifyType = 0;
    verifyTxAppId = '';
    final short =
        eventId.length > 24 ? eventId.substring(0, 24) : eventId;
    verifyRaw = '风控流程启动 eventid=$short…';
    _notify();
    silentUserVerify(() => fetchVerifyInfo(eventId));
  }

  /// 前置静默校验：GET /v1/user_verify?module_id=51。
  static Future<void> silentUserVerify(void Function() then) async {
    try {
      final spec = KugouSigned.request(
        path: '/v1/user_verify',
        params: const {'module_id': '51'},
        method: 'GET',
        base: 'http://gateway.kugou.com',
        bareAuth: true,
      );
      spec?.headers['x-router'] = 'trackercdngz.kugou.com';
      final json = await _send(spec);
      final rawData = json?['data'];
      final d = rawData is Map<String, dynamic> ? rawData : null;
      final auth = _optStr(d, 'auth');
      verifyRaw += auth.isNotEmpty
          ? ' · 静默校验 auth=${auth.length > 12 ? auth.substring(0, 12) : auth}…'
          : ' · 静默校验无 auth';
    } catch (e) {
      verifyRaw += ' · 静默校验异常 $e';
    }
    _notify();
    then();
  }

  /// POST /verifyservice/v3/get_verify_info，取 v_type / txappid。
  static Future<void> fetchVerifyInfo(String eventId) async {
    final body = {
      'eventid': eventId,
      'userid': 0,
      'platid': 2,
      'rtype': 1,
      'wasm': 1,
      'i': '',
      'sid': '',
      'edt': '',
    };
    final spec = KugouSigned.request(
      path: '/verifyservice/v3/get_verify_info',
      params: const {},
      body: body,
      method: 'POST',
      base: 'https://gateway.kugou.com',
      bareAuth: true,
    );
    try {
      final json = await _send(spec);
      final rawData = json?['data'];
      final d = rawData is Map<String, dynamic>
          ? rawData
          : (json ?? const {});
      verifyType = _optInt(d, 'v_type');
      verifyTxAppId = _optStr(d, 'txappid');
      needsCaptcha = verifyType == 23;
      verifyRaw +=
          ' · get_verify_info v_type=$verifyType txappid=$verifyTxAppId url=${_optStr(d, 'url')} biz=${_optStr(d, 'business')} sid=${_optStr(d, 'sessionid')}';
    } catch (e) {
      verifyRaw += ' · get_verify_info 异常 $e';
    }
    _riskFlowActive = false;
    _notify();
  }

  /// POST /v4/verify_user_info。vType 23=滑块 verifycode；32=短信 code。
  static Future<void> submitVerify(
      String eventId,
      int vType,
      String verifycode,
      String sid,
      String edt,
      void Function(String) done) async {
    if (eventId.isEmpty) {
      done('缺 eventid');
      return;
    }
    final tempKey = KugouCrypto.randomKey(16);
    final paramsPlain = vType == 32 ? '{"code":"$verifycode"}' : '{}';
    final paramsHex = KugouCrypto.aesEncrypt(paramsPlain, tempKey) ?? '';
    final pkPlain = '{"key":"$tempKey"}';
    final pk = KugouCrypto.rsaEncryptRaw(pkPlain) ?? '';
    final body = <String, dynamic>{
      'eventid': eventId,
      'userid': KugouSigned.userid,
      'platid': 2,
      'v_type': vType,
      'wasm': 1,
      'i': '',
      'sid': sid,
      'edt': edt,
      'pk': pk,
      'params': paramsHex,
    };
    body[vType == 32 ? 'code' : 'verifycode'] = verifycode;
    final spec = KugouSigned.request(
      path: '/v4/verify_user_info',
      params: const {'clientver': '11510'},
      body: body,
      method: 'POST',
      base: 'https://verifyservice.kugou.com',
      bareAuth: true,
    );
    try {
      final json = await _send(spec);
      final status = json == null ? -1 : _optInt(json, 'status');
      var err = json == null ? 0 : _optInt(json, 'error_code');
      if (err == 0) err = _optInt(json, 'errcode');
      final msg = json == null
          ? ''
          : (_optStr(json, 'error_msg').isNotEmpty
              ? _optStr(json, 'error_msg')
              : _optStr(json, 'errmsg'));
      final ok = status == 1 || (err == 0 && status != 0);
      if (ok) {
        done('验证通过');
        retryAfterVerify();
      } else {
        done('验证失败 status=$status code=$err $msg');
      }
    } catch (e) {
      done('验证异常 $e');
    }
    _notify();
  }

  /// 验证通过后，按缓存上下文原样重发被拦截的请求（同事件只重试一次）。
  static void retryAfterVerify() {
    if (_verifyRetried) {
      retryNotice = '安全验证未通过，请稍后再试';
      _notify();
      return;
    }
    _verifyRetried = true;
    switch (_retryKind) {
      case 'sendCode':
        retryNotice = '验证通过，正在重新获取验证码…';
        verifyRaw += ' · [SSA] 验证成功，重试发码请求';
        sendCode(_retryMobile, (msg) {
          retryNotice = msg;
          message = msg;
          _notify();
        });
        break;
      case 'loginCode':
        retryNotice = '验证通过，正在重新登录…';
        verifyRaw += ' · [SSA] 验证成功，重试验证码登录';
        loginByCode(_retryMobile, _retryCode, (msg) {
          retryNotice = msg;
          message = msg;
          _notify();
        });
        break;
      case 'loginPwd':
        retryNotice = '验证通过，正在重新登录…';
        verifyRaw += ' · [SSA] 验证成功，重试密码登录';
        loginByPassword(_retryAccount, _retryPassword, (msg) {
          retryNotice = msg;
          message = msg;
          _notify();
        });
        break;
      default:
        retryNotice = '验证通过，请重新操作';
    }
    _notify();
  }

  static SidEdt? generateSidEdt() => RiskFingerprint.generate();

  // MARK: - 扫码登录

  static Future<void> startQRLogin() async {
    qrTip = '正在获取二维码…';
    qrUrl = '';
    _qrKey = '';
    closeQR();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final params = <String, String>{
      'appid': '1001',
      'type': '1',
      'plat': '4',
      'qrcode_txt':
          'https://h5.kugou.com/apps/loginQRCode/html/index.html?appid=1005&',
      'srcappid': '2919',
      'dfid': '-',
      'mid': KugouSigned.mid,
      'uuid': '-',
      'clientver': '20489',
      'clienttime': now.toString(),
    };
    final json = await _send(_qrSpec('/v2/qrcode', params));
    final rawData = json?['data'];
    final d = rawData is Map<String, dynamic> ? rawData : null;
    final topStatus = json == null ? -1 : _optInt(json, 'status');
    final dataStatus = d != null ? _optInt(d, 'status') : 0;
    final status = topStatus != 0 ? topStatus : dataStatus;
    final errCode = _optInt(json, 'error_code') != 0
        ? _optInt(json, 'error_code')
        : (d != null ? _optInt(d, 'error_code') : 0);
    final errMsg = _optStr(json, 'error_msg').isNotEmpty
        ? _optStr(json, 'error_msg')
        : (d != null ? _optStr(d, 'error_msg') : _optStr(json, 'errmsg'));
    if (d == null || (status != 200 && status != 1)) {
      final raw = KugouSigned.lastRaw.length > 120
          ? KugouSigned.lastRaw.substring(0, 120)
          : KugouSigned.lastRaw;
      qrTip = '二维码获取失败：$errCode $errMsg [$raw]'.trim();
      return;
    }
    final key = _optStr(d, 'qrcode').isNotEmpty
        ? _optStr(d, 'qrcode')
        : _optStr(d, 'key');
    if (key.isEmpty) {
      qrTip = '二维码获取失败：响应无 qrcode（$errCode）';
      return;
    }
    _qrKey = key;
    qrUrl =
        'https://h5.kugou.com/apps/loginQRCode/html/index.html?qrcode=$key';
    qrTip = '手机打开酷狗 App → 扫一扫 → 确认登录';
    _startPolling();
  }

  static void closeQR() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _qrKey = '';
  }

  static void _startPolling() {
    closeQR();
    _pollCount = 0;
    _pollTimer = Timer(const Duration(seconds: 2), pollOnce);
  }

  static Future<void> pollOnce() async {
    final key = _qrKey;
    if (key.isEmpty) return;
    _pollCount++;
    if (_pollCount > 60) {
      closeQR();
      qrTip = '二维码已过期，点「重新扫码」';
      _notify();
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final params = <String, String>{
      'plat': '4',
      'appid': '1005',
      'srcappid': '2919',
      'qrcode': key,
      'dfid': '-',
      'mid': KugouSigned.mid,
      'uuid': '-',
      'clientver': '20489',
      'clienttime': now.toString(),
    };
    final json = await _send(_qrSpec('/v2/get_userinfo_qrcode', params));
    final rawData = json?['data'];
    final d = rawData is Map<String, dynamic> ? rawData : null;
    if (d == null) {
      _scheduleNext();
      return;
    }
    final st = _optInt(d, 'status');
    if (st == 4) {
      closeQR();
      final token = _optStr(d, 'token');
      final uid = _optInt(d, 'userid');
      if (token.isNotEmpty) {
        persist(token, uid);
      }
      qrTip = '登录成功';
      qrUrl = '';
    } else if (st == 2) {
      qrTip = '已扫码，请在手机上点「确认」';
      _scheduleNext();
    } else if (st == 0) {
      closeQR();
      qrTip = '二维码已过期，点「重新扫码」';
    } else {
      _scheduleNext();
    }
    _notify();
  }

  static void _scheduleNext() {
    if (_qrKey.isEmpty) return;
    _pollTimer = Timer(const Duration(seconds: 2), pollOnce);
  }

  /// 扫码 web 接口：复用签名网关全套头部（UA/dfid/mid/kg-*），仅用 web 盐签名，
  /// 避免裸 GET 缺头部被风控。notSign 先跳过安卓标准签名，再按最终参数重算 web 签名。
  static RequestSpec? _qrSpec(String path, Map<String, String> params) {
    final spec = KugouSigned.request(
      path: path,
      params: params,
      method: 'GET',
      base: 'https://login-user.kugou.com',
      bareAuth: true,
      notSign: true,
    );
    if (spec == null) return null;
    spec.headers['User-Agent'] = 'Android16-1070-11440-130-0-LOGIN-wifi';
    final sig = KugouSigned.webSignature(
        Map<String, String>.from(spec.queryParams));
    spec.queryParams['signature'] = sig;
    return spec;
  }
}
