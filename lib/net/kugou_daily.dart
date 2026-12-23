import 'dart:async';

import 'package:flutter/foundation.dart';

import '../util/background_keepalive.dart';
import 'kugou_auth.dart';
import 'kugou_signed.dart';
import 'prefs.dart';

/// 酷狗概念版每日签到（「听歌领 VIP」+ 8 次广告领时长）自动执行。
///
/// 流程（与开源脚本一致，全部走已登录账号 token）：
/// 1. `POST /youth/v2/report/listen_song` 听歌上报（每天一次，已领过返回 130012）
/// 2. `POST /youth/v1/ad/play_report` 领取 VIP，每次 +3 小时，每天共 8 次，
///    两次之间间隔 30 秒。
/// 结果写入 Prefs，App 冷启动 / 回到前台 / 登录成功后自动检查并续跑，
/// 中断后下一次启动会从服务端返回的 done/remain 继续。
class KugouDaily extends ChangeNotifier {
  KugouDaily._();
  static final KugouDaily I = KugouDaily._();

  static const String _kDate = 'kugouDaily.date';
  static const String _kDone = 'kugouDaily.done';
  static const String _kTotal = 'kugouDaily.total';
  static const String _kVipEnd = 'kugouDaily.vipEnd';
  static const String _kNote = 'kugouDaily.note';
  static const String _kLastAttempt = 'kugouDaily.lastAttempt';

  static const int _adId = 12307537187;
  static const int _maxDaily = 8;
  static const int _gapSeconds = 30;

  String _date = '';
  int done = 0;
  int total = _maxDaily;
  String vipEnd = '';
  String note = '';
  bool running = false;
  int _lastAttempt = 0;
  bool _inited = false;
  String _lastAuthState = '';
  bool _scheduled = false;

  String get _today {
    final n = DateTime.now();
    return '${n.year.toString().padLeft(4, '0')}-'
        '${n.month.toString().padLeft(2, '0')}-'
        '${n.day.toString().padLeft(2, '0')}';
  }

  bool get completedToday => _date == _today && total > 0 && done >= total;
  int get remain => total > done ? total - done : 0;

  /// 卡片第二行展示：今日签到进度 / 状态。
  String get statusText {
    if (!KugouAuth.loggedIn) return '登录后每天自动签到领 VIP';
    if (running) return '正在自动签到 $done/$total 次…';
    if (_date != _today) return '今日尚未签到（打开 App 自动执行）';
    if (completedToday) {
      return '今日已签到 $done/$total 次${note.isNotEmpty && !note.startsWith('失败') ? ' · $note' : ''}';
    }
    return '今日已领 $done/$total 次${note.isNotEmpty ? ' · $note' : ''}';
  }

  String get vipLine => vipEnd.isEmpty ? '' : 'VIP 至 $vipEnd';

  static int _asInt(dynamic v) {
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static String _shortTime(String raw) {
    final s = raw.trim();
    if (s.length >= 16) return s.substring(0, 16);
    return s;
  }

  Future<Map<String, dynamic>?> _send(RequestSpec? spec) {
    final completer = Completer<Map<String, dynamic>?>();
    KugouSigned.send(spec, (json) => completer.complete(json));
    return completer.future;
  }

  void _persist() {
    Prefs.putString(_kDate, _date);
    Prefs.putInt(_kDone, done);
    Prefs.putInt(_kTotal, total);
    Prefs.putString(_kVipEnd, vipEnd);
    Prefs.putString(_kNote, note);
    Prefs.putInt(_kLastAttempt, _lastAttempt);
  }

  void _resetForToday() {
    _date = _today;
    done = 0;
    total = _maxDaily;
    note = '';
    _persist();
  }

  /// 启动时调用一次：恢复进度、监听登录状态、延迟自动执行。
  void init() {
    if (_inited) return;
    _inited = true;
    _date = Prefs.getString(_kDate);
    done = Prefs.getInt(_kDone);
    final savedTotal = Prefs.getInt(_kTotal, _maxDaily);
    total = savedTotal > 0 ? savedTotal : _maxDaily;
    vipEnd = Prefs.getString(_kVipEnd);
    note = Prefs.getString(_kNote);
    _lastAttempt = Prefs.getInt(_kLastAttempt);
    if (_date != _today) {
      _resetForToday();
    }
    _lastAuthState = '${KugouAuth.loggedIn}/${KugouAuth.useridText}';
    KugouAuth.addListener(_onAuthChanged);
    scheduleAuto(delay: const Duration(seconds: 2));
  }

  void _onAuthChanged() {
    final st = '${KugouAuth.loggedIn}/${KugouAuth.useridText}';
    if (st == _lastAuthState) return;
    _lastAuthState = st;
    if (KugouAuth.loggedIn) {
      if (_date != _today) _resetForToday();
      scheduleAuto(delay: const Duration(seconds: 2));
      notifyListeners();
    } else {
      running = false;
      notifyListeners();
    }
  }

  void scheduleAuto({Duration delay = const Duration(seconds: 2)}) {
    if (!KugouAuth.loggedIn) return;
    if (_scheduled) return;
    _scheduled = true;
    Future<void>.delayed(delay, () {
      _scheduled = false;
      maybeAutoRun();
    });
  }

  /// 自动检查：未完成且不是刚失败过时执行。可在冷启动 / 回到前台时重复调用。
  void maybeAutoRun() {
    if (!KugouAuth.loggedIn || running) return;
    if (_date != _today) _resetForToday();
    if (completedToday) {
      // 已领满只刷新一次到期时间展示。
      if (vipEnd.isEmpty) {
        _refreshVip().then((_) => notifyListeners());
      }
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    // 刚失败过 10 分钟内不重复轰炸接口。
    if (note.startsWith('失败') && now - _lastAttempt < 10 * 60 * 1000) {
      notifyListeners();
      return;
    }
    runDaily();
  }

  /// 手动点「立即签到」：忽略失败冷却，立即执行。
  Future<void> runNow() async {
    if (!KugouAuth.loggedIn || running) return;
    if (_date != _today) _resetForToday();
    await runDaily();
  }

  Future<void> runDaily() async {
    if (!KugouAuth.loggedIn || running) return;
    running = true;
    _lastAttempt = DateTime.now().millisecondsSinceEpoch;
    // 整个流程约 4 分钟（8 次 × 30 秒间隔），开前台服务 + 唤醒锁，
    // 否则切后台 / 锁屏后主 isolate 被冻结，进度只能等回前台再续。
    BackgroundKeepAlive.begin('元音正在后台签到', text: '领取酷狗 VIP 时长');
    if (_date != _today) _resetForToday();
    note = '';
    _persist();
    notifyListeners();
    try {
      await _refreshVip();
      await _reportListen();
      while (remain > 0) {
        if (!KugouAuth.loggedIn) {
          note = '失败：酷狗登录已失效，请重新登录';
          break;
        }
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final spec = KugouSigned.request(
          path: '/youth/v1/ad/play_report',
          body: {
            'ad_id': _adId,
            'play_end': nowMs,
            'play_start': nowMs - 30000,
          },
          method: 'POST',
          // 与概念版登录/取址保持同一套 appid=3116 凭证。
          useLite: true,
        );
        final json = await _send(spec);
        final status = _asInt(json?['status']);
        final code = _asInt(json?['error_code']);
        if (status == 1) {
          final data = json?['data'];
          var serverDone = 0;
          var serverTotal = total;
          var award = 0;
          if (data is Map) {
            serverDone = _asInt(data['done']);
            serverTotal = _asInt(data['total']);
            award = _asInt(data['award_vip_hour']);
          }
          done = serverDone > 0 ? serverDone : done + 1;
          if (serverTotal > 0) total = serverTotal;
          if (done > total) total = done;
          note = award > 0 ? '每次 +${award}h' : '';
          _persist();
          notifyListeners();
          BackgroundKeepAlive.update('元音正在后台签到',
              text: '已领 $done/$total 次');
          if (done >= total) break;
          // 下一次领取前间隔 30 秒（服务端限制）。
          await Future<void>.delayed(const Duration(seconds: _gapSeconds));
        } else if (code == 30002 || code == 130012) {
          // 30002 今日次数已用完 / 130012 今日已领取
          done = total;
          note = '今日已领完';
          _persist();
          break;
        } else if (code == 51002 || code == 20018) {
          note = '失败：酷狗登录已过期，请重新登录';
          _persist();
          break;
        } else {
          final msg = (json?['error_msg'] ?? '').toString().trim();
          note = '失败：$code${msg.isEmpty ? '' : ' $msg'}';
          _persist();
          break;
        }
      }
      if (done >= total) note = '今日已领完';
      await _refreshVip();
    } catch (e) {
      note = '失败：$e';
      _persist();
    } finally {
      running = false;
      _date = _today;
      _persist();
      BackgroundKeepAlive.end();
      notifyListeners();
    }
  }

  /// 听歌上报（失败不阻断领 VIP）。
  Future<void> _reportListen() async {
    final spec = KugouSigned.request(
      path: '/youth/v2/report/listen_song',
      params: const {'clientver': '10566'},
      body: const {'mixsongid': 666075191},
      method: 'POST',
      base: 'https://gateway.kugou.com',
      useLite: true,
    );
    spec?.headers['User-Agent'] =
        'Android13-1070-10566-201-0-ReportPlaySongToServerProtocol-wifi';
    final json = await _send(spec);
    final status = _asInt(json?['status']);
    final code = _asInt(json?['error_code']);
    // status=1 或 130012（今日已领取）都算听歌步骤完成。
    if (status != 1 && code != 130012) {
      // 仅记录，真正领 VIP 还会再试。
      debugPrint('kugou listen report: status=$status code=$code');
    }
  }

  /// 查询概念版 VIP 到期时间用于展示。
  Future<void> _refreshVip() async {
    if (!KugouAuth.loggedIn) return;
    try {
      final spec = KugouSigned.request(
        path: '/v1/get_union_vip',
        params: const {
          'busi_type': 'concept',
          'opt_product_types': 'dvip,qvip',
          'product_type': 'svip',
        },
        method: 'GET',
        base: 'https://kugouvip.kugou.com',
        useLite: true,
      );
      final json = await _send(spec);
      if (_asInt(json?['status']) != 1) return;
      final data = json?['data'];
      if (data is! Map) return;
      final list = data['busi_vip'];
      if (list is! List) return;
      Map? concept;
      for (final e in list) {
        if (e is Map && e['busi_type'] == 'concept') {
          concept = e;
          break;
        }
      }
      if (concept == null && list.isNotEmpty && list.first is Map) {
        concept = list.first as Map;
      }
      if (concept == null) return;
      final end = (concept['vip_end_time'] ?? '').toString();
      final isVip = _asInt(concept['is_vip']) == 1;
      if (end.isNotEmpty) {
        vipEnd = isVip ? _shortTime(end) : '';
      } else if (!isVip) {
        vipEnd = '';
      }
      Prefs.putString(_kVipEnd, vipEnd);
      notifyListeners();
    } catch (_) {}
  }
}
