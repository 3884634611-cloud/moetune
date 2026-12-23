import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../net/netease_auth.dart';
import '../theme/app_theme.dart';
import '../widgets/remote_image.dart';

/// 网易云账号页：已登录展示资料；未登录支持扫码登录与粘贴 Cookie 登录。
class NeteaseLoginPage extends StatefulWidget {
  const NeteaseLoginPage({super.key});

  @override
  State<NeteaseLoginPage> createState() => _NeteaseLoginPageState();
}

class _NeteaseLoginPageState extends State<NeteaseLoginPage> {
  int _tab = 0; // 0 扫码 1 Cookie
  final _cookieCtrl = TextEditingController();
  bool _saving = false;
  String _tip = '';

  @override
  void initState() {
    super.initState();
    NeteaseAuth.I.addListener(_onAuth);
    if (!NeteaseAuth.I.loggedIn) {
      NeteaseAuth.I.startQr();
    }
  }

  @override
  void dispose() {
    NeteaseAuth.I.removeListener(_onAuth);
    NeteaseAuth.I.closeQr();
    _cookieCtrl.dispose();
    super.dispose();
  }

  void _onAuth() {
    if (mounted) setState(() {});
  }

  Future<void> _saveCookie() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _tip = '正在校验 Cookie…';
    });
    final msg = await NeteaseAuth.I.saveCookie(_cookieCtrl.text);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _tip = msg;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final auth = NeteaseAuth.I;
    return Scaffold(
      backgroundColor: theme.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back, color: theme.text),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 2),
                  Text('网易云账号',
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          color: theme.text)),
                ],
              ),
              const SizedBox(height: 12),
              if (auth.loggedIn) _loggedInView(theme, auth) else _loginView(theme, auth),
            ],
          ),
        ),
      ),
    );
  }

  Widget _loggedInView(AppTheme theme, NeteaseAuth auth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 14),
        Center(
          child: ClipOval(
            child: SizedBox(
              width: 76,
              height: 76,
              child: RemoteImage(url: auth.avatar, placeholderSize: 28),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            auth.nickname.isEmpty ? '网易云账号' : auth.nickname,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: theme.text),
          ),
        ),
        const SizedBox(height: 5),
        Center(
          child: Text(
            'UID ${auth.userId} · ${auth.vipText}',
            style: TextStyle(fontSize: 12, color: theme.textMuted),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: theme.border),
          ),
          child: Text(
            '播放地址、歌词、Hi-Res 补档都会走这个账号。'
            '若播放提示「未登录」或「VIP 专享」，先确认网易云会员是否过期。',
            style: TextStyle(fontSize: 12, height: 1.6, color: theme.textMuted),
          ),
        ),
        const SizedBox(height: 18),
        OutlinedButton(
          onPressed: () async {
            await NeteaseAuth.I.logout();
            if (mounted) setState(() => _tip = '已退出登录');
          },
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.redAccent,
            side: BorderSide(color: Colors.redAccent.withValues(alpha: 0.5)),
            padding: const EdgeInsets.symmetric(vertical: 13),
          ),
          child: const Text('退出登录'),
        ),
        if (_tip.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(_tip, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: theme.textMuted)),
        ],
      ],
    );
  }

  Widget _loginView(AppTheme theme, NeteaseAuth auth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _tabBtn(theme, '扫码登录', 0)),
            const SizedBox(width: 8),
            Expanded(child: _tabBtn(theme, 'Cookie 登录（备用）', 1)),
          ],
        ),
        const SizedBox(height: 16),
        if (_tab == 0) _qrView(theme, auth) else _cookieView(theme),
        if (_tip.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(_tip, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: theme.textMuted)),
        ],
      ],
    );
  }

  Widget _tabBtn(AppTheme theme, String text, int idx) {
    final selected = _tab == idx;
    return GestureDetector(
      onTap: () {
        setState(() {
          _tab = idx;
          _tip = '';
        });
        if (idx == 0 && !NeteaseAuth.I.loggedIn && NeteaseAuth.I.qrUrl.isEmpty) {
          NeteaseAuth.I.startQr();
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? theme.primary : theme.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? theme.primary : theme.border),
        ),
        alignment: Alignment.center,
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : theme.textMuted,
          ),
        ),
      ),
    );
  }

  Widget _qrView(AppTheme theme, NeteaseAuth auth) {
    final hasQr = auth.qrUrl.isNotEmpty;
    return Column(
      children: [
        Container(
          width: 228,
          height: 228,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: theme.border),
          ),
          alignment: Alignment.center,
          child: auth.qrLoading
              ? const CircularProgressIndicator(strokeWidth: 2)
              : hasQr
                  ? QrImageView(
                      data: auth.qrUrl,
                      size: 196,
                      backgroundColor: Colors.white,
                    )
                  : Text(
                      '点下方按钮生成二维码',
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
        ),
        const SizedBox(height: 12),
        Text(
          auth.qrTip.isEmpty ? '打开网易云音乐 App → 扫一扫' : auth.qrTip,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: theme.textMuted),
        ),
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: auth.qrLoading ? null : () => auth.startQr(),
          icon: const Icon(Icons.refresh, size: 16),
          label: const Text('刷新二维码'),
        ),
        const SizedBox(height: 4),
        Text(
          '扫码后请在手机上点确认；Cookie 只存本机。',
          style: TextStyle(fontSize: 11, color: theme.textFaint),
        ),
      ],
    );
  }

  Widget _cookieView(AppTheme theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _cookieCtrl,
          maxLines: 4,
          style: TextStyle(fontSize: 12, color: theme.text),
          decoration: InputDecoration(
            hintText: 'MUSIC_U=xxxx; __csrf=yyyy\n（或只粘贴 MUSIC_U 的值）',
            hintStyle: TextStyle(fontSize: 12, color: theme.textFaint),
            filled: true,
            fillColor: theme.searchBg,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: theme.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: theme.border),
            ),
          ),
        ),
        const SizedBox(height: 10),
        FilledButton(
          onPressed: _saving ? null : _saveCookie,
          style: FilledButton.styleFrom(
            backgroundColor: theme.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          child: Text(_saving ? '校验中…' : '确认登录'),
        ),
        const SizedBox(height: 12),
        Text(
          '电脑浏览器打开 music.163.com 并登录 → F12 → Application → Cookies → '
          '复制 MUSIC_U 这一条（或复制完整 Cookie）粘贴到上面。\n'
          'Cookie 只保存在本机，不会上传到其他服务器。',
          style: TextStyle(fontSize: 11, height: 1.6, color: theme.textMuted),
        ),
      ],
    );
  }
}
