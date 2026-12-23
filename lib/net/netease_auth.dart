import 'dart:async';

import 'package:flutter/foundation.dart';

import 'netease_api.dart';
import 'prefs.dart';

/// 网易云账号状态（单例 ChangeNotifier）：Cookie 只存本机，二维码登录 / Cookie 粘贴登录。
class NeteaseAuth extends ChangeNotifier {
  NeteaseAuth._();
  static final NeteaseAuth I = NeteaseAuth._();

  static const String _kCookie = 'netease.cookie';
  static const String _kNickname = 'netease.nickname';
  static const String _kAvatar = 'netease.avatar';
  static const String _kUid = 'netease.uid';
  static const String _kVip = 'netease.vip';

  /// 内置网易云登录态（来自用户已登录的 App，仅本机使用；过期后可在页面重新登录覆盖）。
  static const String _kBuiltinCookie =
      'os=pc; appver=8.9.70; deviceId=6F3C1DE846BEBD1A6D2D281D547BC8AB; __csrf=12ea480aff0281d78821ce4e5a59dd37; NMTID=00OOtK28YxV5SBT7UULqkuvPL-to-gAAAGiRmTd8g; MUSIC_U=00C0437ACBC51E97D80F07972466C463E8EFDC7179142CA993E51DFF08C9D64FDBD55758E4A3028B272D1E14CE0048BA1F7C6036F77337ECB4377062FFAEDBBCEA39F1277E2AA365BE925DF67C6B4504C32FC5A1822D3B7667E3D130BDBFB44FC9CD2F90D5EE730A144983B258A78E760686ADBA913A0D141417AAFB6E0F105C593F73D55627CFF72EA15780D27A251D7918200C68C4A27E9B7E170DFE37FDBD862D83B9E73E2BDE72970B63E222AF6A122EEE934D60AD0371AA1A7C69F96F89506927EA548833C292E87ED13382EC566DB48C75D6E2D21317991CC4F583445C6AE427485AFC7988AE341561FCE508D41866C87A4259B88E2E4B35909452106036DC2FACDFF715814488AC487AE5EC53258F0F9AEF4DDF071A5BA14BFEB1C0B0BAA8E0AC0FCB649C523AE8A6B0B258F1DB6B51FF3BA0F75B70F07F0220EE9DDDA8CF35EA21F4F05ADBD58099900BFC9A49D1A35A95B0BCF4AF66A6A63ACF3FCE7BF625BDABDD4EF03F4D071F05E92950D5104850502DC78C4B65632E541D136E979FEDD5B315D9B78F3328102CD96695A2';

  String cookie = '';
  String nickname = '';
  String avatar = '';
  int userId = 0;
  int vipType = 0;

  bool get loggedIn => cookie.isNotEmpty;
  bool get isVip => vipType > 0;
  String get vipText => isVip ? 'VIP' : '未开通 VIP';

  // MARK: - 扫码登录状态

  String qrKey = '';
  String qrUrl = '';
  String qrTip = '';
  bool qrLoading = false;
  Timer? _qrTimer;

  static void init() {
    final a = I;
    a.cookie = Prefs.getString(_kCookie);
    if (a.cookie.isEmpty) {
      a.cookie = _kBuiltinCookie;
      Prefs.putString(_kCookie, a.cookie);
    }
    a.nickname = Prefs.getString(_kNickname);
    a.avatar = Prefs.getString(_kAvatar);
    a.userId = Prefs.getInt(_kUid);
    a.vipType = Prefs.getInt(_kVip);
    if (a.loggedIn) {
      a.refreshProfile();
    }
  }

  /// 把用户粘贴的 Cookie（完整 Cookie 或只给 MUSIC_U 值）规整成请求头格式。
  static String? normalizeCookie(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    if (!s.contains('=')) {
      // 只粘贴了 MUSIC_U 的值。MUSIC_U 通常 100+ 字符。
      if (s.length >= 20 && !s.contains(' ')) {
        return 'os=pc; appver=8.9.70; MUSIC_U=$s';
      }
      return null;
    }
    final map = <String, String>{};
    for (final kv in s.split(';')) {
      final piece = kv.trim();
      final idx = piece.indexOf('=');
      if (idx <= 0) continue;
      map[piece.substring(0, idx).trim()] = piece.substring(idx + 1).trim();
    }
    final musicU = map['MUSIC_U'];
    if (musicU == null || musicU.isEmpty) return null;
    // 24bit 母带（jymaster）需要 os=pc 与 appver 字段，按客户端顺序保留。
    final out = <String>[
      'os=${map['os'] ?? 'pc'}',
      'appver=${map['appver'] ?? '8.9.70'}',
    ];
    for (final key in const ['deviceId', '__csrf', 'NMTID']) {
      final v = map[key];
      if (v != null && v.isNotEmpty) out.add('$key=$v');
    }
    out.add('MUSIC_U=$musicU');
    return out.join('; ');
  }

  /// 保存 Cookie 并读取账号资料；返回给 UI 显示的提示文字。
  Future<String> saveCookie(String raw) async {
    final c = normalizeCookie(raw);
    if (c == null) return '没找到 MUSIC_U，请复制完整 Cookie';
    cookie = c;
    await Prefs.putString(_kCookie, c);
    notifyListeners();
    final ok = await refreshProfile();
    if (!ok) return 'Cookie 已保存，但读取账号失败（可能已过期）';
    return '登录成功：${nickname.isEmpty ? '网易云账号' : nickname}';
  }

  Future<bool> refreshProfile() async {
    if (cookie.isEmpty) return false;
    final profile = await NeteaseAPI.account(cookie);
    if (profile == null) return false;
    nickname = (profile['nickname'] ?? '').toString();
    avatar = (profile['avatar'] ?? '').toString();
    userId = (profile['uid'] as int?) ?? 0;
    vipType = (profile['vipType'] as int?) ?? 0;
    await Prefs.putString(_kNickname, nickname);
    await Prefs.putString(_kAvatar, avatar);
    await Prefs.putInt(_kUid, userId);
    await Prefs.putInt(_kVip, vipType);
    notifyListeners();
    return true;
  }

  Future<void> logout() async {
    closeQr();
    cookie = '';
    nickname = '';
    avatar = '';
    userId = 0;
    vipType = 0;
    await Prefs.remove(_kCookie);
    await Prefs.remove(_kNickname);
    await Prefs.remove(_kAvatar);
    await Prefs.remove(_kUid);
    await Prefs.remove(_kVip);
    notifyListeners();
  }

  // MARK: - 二维码登录

  Future<void> startQr() async {
    closeQr();
    qrLoading = true;
    qrTip = '正在生成二维码…';
    notifyListeners();
    final key = await NeteaseAPI.qrUnikey();
    if (key == null) {
      qrLoading = false;
      qrTip = '二维码生成失败，请检查网络后重试';
      notifyListeners();
      return;
    }
    qrKey = key;
    qrUrl = 'https://music.163.com/login?codekey=$key';
    qrLoading = false;
    qrTip = '打开网易云音乐 App → 扫一扫';
    notifyListeners();
    _qrTimer?.cancel();
    _qrTimer = Timer.periodic(const Duration(seconds: 2), (_) => _pollQr(key));
  }

  Future<void> _pollQr(String key) async {
    if (qrKey != key) return;
    final r = await NeteaseAPI.qrPoll(key);
    if (qrKey != key) return;
    if (r.code == 800) {
      closeQr();
      qrTip = '二维码已过期，点「刷新二维码」重试';
      notifyListeners();
      return;
    }
    if (r.code == 802) {
      qrTip = '已扫码，请在手机上点击确认';
      notifyListeners();
      return;
    }
    if (r.code == 803) {
      _qrTimer?.cancel();
      _qrTimer = null;
      final ck = r.cookie;
      qrKey = '';
      qrUrl = '';
      qrLoading = false;
      if (ck.isEmpty) {
        qrTip = '扫码成功但没拿到 Cookie，请改用 Cookie 登录';
        notifyListeners();
        return;
      }
      final msg = await saveCookie(ck);
      qrTip = msg;
      notifyListeners();
    }
  }

  void closeQr() {
    _qrTimer?.cancel();
    _qrTimer = null;
    if (qrKey.isNotEmpty || qrUrl.isNotEmpty || qrLoading) {
      qrKey = '';
      qrUrl = '';
      qrLoading = false;
    }
  }
}
