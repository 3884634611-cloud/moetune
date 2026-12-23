import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../net/kugou_auth.dart';
import '../net/kugou_favorites.dart';
import '../player/player_store.dart';
import '../player/playlist_store.dart';
import '../theme/app_theme.dart';
import '../widgets/remote_image.dart';
import 'captcha_page.dart';

/// 登录 / 账号页，对齐安卓 `ui/LoginScreen.kt`：
/// 顶部关闭钮 + 品牌 logo；已登录展示资料 Pane；未登录三 Tab —— 验证码 / 密码 / 扫码。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  static const _tabs = [
    ('验证码登录', '概念版通道 · 签到领 VIP 与会员曲请用此方式'),
    ('密码登录', '使用酷狗账号密码登录'),
    ('扫码登录', '使用酷狗音乐 App 扫码授权登录'),
  ];

  int _tab = 0; // 0 验证码 1 密码 2 扫码
  final _mobile = TextEditingController();
  final _code = TextEditingController();
  final _account = TextEditingController();
  final _password = TextEditingController();
  final _verifyInput = TextEditingController();
  final _codeFocus = FocusNode();
  bool _sending = false;
  bool _logging = false;
  bool _captchaOpened = false;
  String _tip = '';

  @override
  void initState() {
    super.initState();
    KugouAuth.addListener(_reload);
    _mobile.text = KugouAuth.prefillMobile;
    _tip = '';
    if (KugouAuth.loggedIn) {
      KugouAuth.refreshProfile();
      KugouAuth.loadGrade();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.read<PlayerStore>().syncFavoritesFromCloud();
          context.read<PlaylistStore>().syncFromCloud();
        }
      });
    }
  }

  @override
  void dispose() {
    KugouAuth.removeListener(_reload);
    KugouAuth.closeQR();
    _mobile.dispose();
    _code.dispose();
    _account.dispose();
    _password.dispose();
    _verifyInput.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {});
    if (KugouAuth.loggedIn) {
      context.read<PlayerStore>().syncFavoritesFromCloud();
      context.read<PlaylistStore>().syncFromCloud();
    }
    _maybeAutoCaptcha();
  }

  void _switchTab(int i) {
    setState(() => _tab = i);
    if (i == 2) KugouAuth.startQRLogin().then((_) => _reload());
  }

  void _openCaptcha() {
    _captchaOpened = true;
    Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => const CaptchaPage()))
        .then((ok) {
      _reload();
      if (ok == true) {
        _switchTab(0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _codeFocus.requestFocus();
        });
      }
    });
  }

  /// 风控识别为滑块（v_type=23）后自动拉起验证页，无需再点按钮。
  void _maybeAutoCaptcha() {
    if (KugouAuth.loggedIn || _captchaOpened) return;
    if (!KugouAuth.needsCaptcha && KugouAuth.verifyType != 23) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openCaptcha();
    });
  }

  String get _notice => KugouAuth.retryNotice;

  Future<void> _sendCode() async {
    if (_mobile.text.trim().length < 11) {
      setState(() => _tip = '手机号要 11 位');
      return;
    }
    if (_sending) return;
    setState(() {
      _sending = true;
      _captchaOpened = false;
      _tip = '';
    });
    await KugouAuth.sendCode(_mobile.text.trim(), (msg) {
      setState(() {
        _sending = false;
        _tip = msg;
      });
    });
  }

  Future<void> _loginByCode() async {
    if (_mobile.text.trim().length < 11) {
      setState(() => _tip = '手机号要 11 位');
      return;
    }
    if (_code.text.trim().length < 4) {
      setState(() => _tip = '验证码至少 4 位');
      return;
    }
    if (_logging) return;
    setState(() {
      _logging = true;
      _tip = '正在请求酷狗…';
    });
    await KugouAuth.loginByCode(_mobile.text.trim(), _code.text.trim(), (msg) {
      setState(() {
        _logging = false;
        _tip = msg;
      });
    });
  }

  Future<void> _loginByPwd() async {
    if (_account.text.trim().isEmpty) {
      setState(() => _tip = '账号要填');
      return;
    }
    if (_password.text.trim().isEmpty) {
      setState(() => _tip = '密码要填');
      return;
    }
    if (_logging) return;
    setState(() {
      _logging = true;
      _tip = '正在请求酷狗…';
    });
    await KugouAuth.loginByPassword(
        _account.text.trim(), _password.text.trim(), (msg) {
      setState(() {
        _logging = false;
        _tip = msg;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    context.watch<PlayerStore>();
    final loggedIn = KugouAuth.loggedIn;
    return Scaffold(
      backgroundColor: theme.bg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _closeRow(theme),
              const SizedBox(height: 14),
              _logo(),
              const SizedBox(height: 12),
              Text(loggedIn ? '我的账号' : '登录 元音',
                  style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: theme.text)),
              const SizedBox(height: 6),
              Text(
                loggedIn
                    ? '收藏与听歌记录已同步到云端'
                    : _tabs[_tab].$2,
                style: TextStyle(fontSize: 13, color: theme.textMuted),
              ),
              const SizedBox(height: 20),
              loggedIn ? _profilePane(theme) : _loginPane(theme),
              const SizedBox(height: 20),
              Text(
                '登录凭证仅保存在本机安全存储，用于同步你的酷狗账号数据',
                style: TextStyle(fontSize: 11, color: theme.textFaint),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // MARK: - 顶栏

  Widget _closeRow(AppTheme theme) {
    return Row(
      children: [
        const Spacer(),
        GestureDetector(
          onTap: () => Navigator.of(context).pop(),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: theme.bgSecondary,
            ),
            alignment: Alignment.center,
            child: Icon(Icons.close, size: 20, color: theme.textMuted),
          ),
        ),
      ],
    );
  }

  Widget _logo() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Image.asset(
        'assets/icon/launcher.png',
        width: 72,
        height: 72,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) => Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: const Color(0xFF3F8F89),
            borderRadius: BorderRadius.circular(18),
          ),
          alignment: Alignment.center,
          child: const Icon(Icons.music_note, size: 32, color: Colors.white),
        ),
      ),
    );
  }

  // MARK: - 未登录

  Widget _loginPane(AppTheme theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tabBar(theme),
        const SizedBox(height: 22),
        if (_tab == 0) _codePane(theme),
        if (_tab == 1) _pwdPane(theme),
        if (_tab == 2) _qrPane(theme),
        _riskPane(theme),
        const SizedBox(height: 16),
        if (_notice.isNotEmpty)
          Text(_notice,
              style: TextStyle(
                  fontSize: 12,
                  color: KugouAuth.loggedIn ? theme.textMuted : theme.primary)),
      ],
    );
  }

  Widget _tabBar(AppTheme theme) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: theme.bgSecondary,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.border),
      ),
      child: Row(
        children: [
          for (var i = 0; i < _tabs.length; i++)
            Expanded(
              child: GestureDetector(
                onTap: () {
                  _switchTab(i);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: _tab == i ? theme.card : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    _tabs[i].$1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: _tab == i
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: _tab == i ? theme.primary : theme.textMuted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _field(
    AppTheme theme,
    TextEditingController c,
    String hint, {
    bool obscure = false,
    bool digits = false,
    FocusNode? focusNode,
  }) {
    return TextField(
      controller: c,
      focusNode: focusNode,
      maxLines: 1,
      obscureText: obscure,
      keyboardType: digits ? TextInputType.phone : TextInputType.text,
      onChanged: digits
          ? (v) {
              final d = v.replaceAll(RegExp(r'[^0-9]'), '');
              if (d != v) {
                c.value = TextEditingValue(
                    text: d,
                    selection: TextSelection.collapsed(offset: d.length));
              }
            }
          : null,
      style: TextStyle(fontSize: 14, color: theme.text),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(fontSize: 13, color: theme.textFaint),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: theme.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: theme.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: theme.primary),
        ),
      ),
    );
  }

  Widget _codePane(AppTheme theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(theme, _mobile, '手机号', digits: true),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: _field(theme, _code, '验证码', digits: true, focusNode: _codeFocus)),
            const SizedBox(width: 10),
            ElevatedButton(
              onPressed: _sending ? null : _sendCode,
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.primary,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 12),
              ),
              child: Text(_sending ? '发送中…' : '获取验证码',
                  style: const TextStyle(fontSize: 12, color: Colors.white)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _primaryButton(
          theme,
          _logging ? '登录中…' : '登录',
          _logging ? null : _loginByCode,
        ),
        const SizedBox(height: 12),
        if (_tip.isNotEmpty)
          Text(_tip,
              style: TextStyle(
                  fontSize: 12,
                  color:
                      KugouAuth.loggedIn ? theme.textMuted : theme.primary)),
        _riskHint(theme),
      ],
    );
  }

  Widget _pwdPane(AppTheme theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(theme, _account, '手机号 / 邮箱 / 酷狗号'),
        const SizedBox(height: 14),
        _field(theme, _password, '密码', obscure: true),
        const SizedBox(height: 14),
        _primaryButton(
          theme,
          _logging ? '登录中…' : '登录',
          _logging ? null : _loginByPwd,
        ),
        const SizedBox(height: 12),
        if (_tip.isNotEmpty)
          Text(_tip,
              style: TextStyle(
                  fontSize: 12,
                  color:
                      KugouAuth.loggedIn ? theme.textMuted : theme.primary)),
        _riskHint(theme),
      ],
    );
  }

  Widget _qrPane(AppTheme theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 260,
          height: 260,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: theme.border),
          ),
          alignment: Alignment.center,
          child: KugouAuth.qrUrl.isNotEmpty
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    QrImageView(
                      data: KugouAuth.qrUrl,
                      version: QrVersions.auto,
                      size: 210,
                      backgroundColor: Colors.white,
                      eyeStyle: const QrEyeStyle(
                          eyeShape: QrEyeShape.square, color: Colors.black),
                      dataModuleStyle: const QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: Colors.black),
                      errorStateBuilder: (ctx, err) =>
                          const Text('二维码生成失败'),
                    ),
                    const SizedBox(height: 10),
                    Text(KugouAuth.qrTip,
                        style: TextStyle(
                            fontSize: 11, color: theme.textMuted),
                        textAlign: TextAlign.center),
                  ],
                )
              : Text(KugouAuth.qrTip.isEmpty ? '正在生成二维码…' : KugouAuth.qrTip,
                  style: TextStyle(fontSize: 13, color: theme.textMuted)),
        ),
        const SizedBox(height: 14),
        Text(
          KugouAuth.loggedIn ? '登录成功' : '打开酷狗音乐 App，扫一扫登录',
          style: TextStyle(
              fontSize: 13,
              color: KugouAuth.loggedIn ? theme.primary : theme.textMuted),
        ),
        TextButton(
          onPressed: () =>
              KugouAuth.startQRLogin().then((_) => _reload()),
          child: Text('刷新二维码',
              style: TextStyle(fontSize: 12, color: theme.primary)),
        ),
      ],
    );
  }

  // MARK: - 风控验证

  /// 可见区诊断小字：紧跟登录按钮下方，避免被键盘挡在滚动区外。
  Widget _riskHint(AppTheme theme) {
    if (KugouAuth.riskDetail.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(KugouAuth.riskDetail,
          style: TextStyle(fontSize: 10, color: theme.textFaint)),
    );
  }

  Widget _riskPane(AppTheme theme) {
    final hasRisk = KugouAuth.verifyType != 0 ||
        KugouAuth.needsCaptcha ||
        KugouAuth.riskDetail.isNotEmpty;
    if (!hasRisk) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('安全验证',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: theme.text)),
          const SizedBox(height: 6),
          Text(
            KugouAuth.verifyType == 32
                ? '需要短信二次验证，请输入收到的验证码。'
                : KugouAuth.needsCaptcha
                    ? '需要滑块验证，真机环境将拉起腾讯防水墙。'
                    : KugouAuth.riskDetail,
            style: TextStyle(fontSize: 11, color: theme.textMuted),
          ),
          if (KugouAuth.verifyType == 32) ...[
            const SizedBox(height: 10),
            _field(theme, _verifyInput, '二次验证码'),
            const SizedBox(height: 12),
            _primaryButton(theme, '提交验证', () {
              final fp = KugouAuth.generateSidEdt();
              KugouAuth.submitVerify(
                KugouAuth.lastEventId,
                KugouAuth.verifyType,
                _verifyInput.text.trim(),
                fp?.sid ?? '',
                fp?.edt ?? '',
                (msg) => _reload(),
              );
            }),
          ] else if (KugouAuth.needsCaptcha ||
              KugouAuth.verifyType == 23) ...[
            const SizedBox(height: 12),
            _primaryButton(theme, '打开滑块验证', _openCaptcha),
          ],
          if (KugouAuth.verifyRaw.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(KugouAuth.verifyRaw,
                style: TextStyle(fontSize: 10, color: theme.textFaint)),
          ],
        ],
      ),
    );
  }

  // MARK: - 已登录资料

  Widget _profilePane(AppTheme theme) {
    final avatar = KugouAuth.avatar;
    final nickname =
        KugouAuth.nickname.isNotEmpty ? KugouAuth.nickname : '酷狗用户';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 72,
          height: 72,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: avatar.isNotEmpty ? theme.bgSecondary : theme.primary,
          ),
          child: avatar.isNotEmpty
              ? RemoteImage(url: avatar)
              : Center(
                  child: Text(nickname.substring(0, 1),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.bold)),
                ),
        ),
        const SizedBox(height: 16),
        Text(nickname,
            style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: theme.text)),
        const SizedBox(height: 4),
        Text('UID ${KugouAuth.useridText}',
            style: TextStyle(fontSize: 12, color: theme.textMuted)),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            StatCell(value: KugouAuth.levelText, label: '等级'),
            const SizedBox(width: 32),
            StatCell(value: KugouAuth.listenText, label: '累计听歌'),
          ],
        ),
        const SizedBox(height: 16),
        _primaryButton(theme, '退出登录', () {
          KugouAuth.logout();
          context.read<PlayerStore>().resetCloudSync();
          context.read<PlaylistStore>().resetCloudSync();
          _reload();
        }),
        if (KugouFavorites.favNote.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(KugouFavorites.favNote,
              style: TextStyle(fontSize: 10, color: theme.textFaint)),
        ],
      ],
    );
  }

  Widget _primaryButton(
      AppTheme theme, String label, VoidCallback? onTap) {
    return SizedBox(
      height: 46,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: theme.primary,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Text(label,
            style: const TextStyle(
                fontSize: 15,
                color: Colors.white,
                fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// 资料页统计格：主色大字 + 灰色标签。
class StatCell extends StatelessWidget {
  final String value;
  final String label;
  const StatCell({super.key, required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value,
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: theme.primary)),
        const SizedBox(height: 2),
        Text(label,
            style: TextStyle(fontSize: 11, color: theme.textMuted)),
      ],
    );
  }
}
