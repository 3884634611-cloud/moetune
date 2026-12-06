import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../net/kugou_auth.dart';
import '../net/kugou_crypto.dart';
import '../theme/app_theme.dart';

/// 腾讯防水墙（TCaptcha）滑块桥接屏，对齐安卓 `ui/CaptchaScreen.kt`。
///
/// WebView 注入 HTML 加载 TCaptcha.js，用服务端下发的 txappid 实例化
/// TencentCaptcha 并 show()；滑过回调 ret==0，拼 `KGCodeTX|{ticket,randstr,txappid}`
/// 经 JS channel 回原生；原生带 sid/edt 调 submitVerify，通过后返回登录页由其重发。
class CaptchaPage extends StatefulWidget {
  const CaptchaPage({super.key});

  @override
  State<CaptchaPage> createState() => _CaptchaPageState();
}

class _CaptchaPageState extends State<CaptchaPage> {
  late final WebViewController _controller;
  String _status = '正在拉起安全验证…';

  @override
  void initState() {
    super.initState();
    final appid = KugouAuth.verifyTxAppId.isEmpty ? '0' : KugouAuth.verifyTxAppId;
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('NativeBridge', onMessageReceived: (msg) {
        final payload = msg.message;
        if (payload.startsWith('KGCodeTX|')) {
          _submit(payload);
        } else {
          setState(() => _status = '未通过：$payload');
        }
      })
      ..loadHtmlString(_buildHtml(appid),
          baseUrl: 'https://turing.captcha.qcloud.com/');
  }

  void _submit(String verifycode) {
    final se = KugouAuth.generateSidEdt();
    if (se == null) {
      final err = KugouCrypto.lastError.isEmpty ? '未知' : KugouCrypto.lastError;
      setState(() => _status = '指纹生成失败：$err');
      return;
    }
    KugouAuth.submitVerify(
      KugouAuth.lastEventId,
      KugouAuth.verifyType,
      verifycode,
      se.sid,
      se.edt,
      (msg) {
        setState(() => _status = msg);
        if (msg == '验证通过' && mounted) Navigator.of(context).pop(true);
      },
    );
  }

  String _buildHtml(String appid) {
    return '''
        <!DOCTYPE html>
        <html>
        <head>
            <meta charset="utf-8" />
            <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no" />
            <style>
                html,body{margin:0;padding:0;background:#fff;height:100%;width:100%;overflow:hidden;}
                #tip{padding:16px;font-size:14px;color:#666;font-family:sans-serif;}
                #tcaptcha_transform_dy,
                [id^="tcaptcha_transform"],
                .tcaptcha_transform {
                    position: fixed !important;
                    inset: 0 !important;
                    width: 100% !important;
                    height: 100% !important;
                    display: block !important;
                    opacity: 1 !important;
                    overflow: hidden !important;
                    transform: none !important;
                    background: #fff !important;
                }
                #tcaptcha_transform_dy iframe,
                [id^="tcaptcha_transform"] iframe,
                .tcaptcha_transform iframe {
                    width: 100% !important;
                    height: 100% !important;
                    border: 0 !important;
                    display: block !important;
                }
            </style>
        </head>
        <body>
            <div id="tip">请完成滑块验证…</div>
            <script>
              var TXAPPID = "$appid";
              function boot() {
                var s = document.createElement('script');
                s.src = 'https://turing.captcha.qcloud.com/TCaptcha.js';
                s.onload = function () {
                  try {
                    var c = new TencentCaptcha(TXAPPID, function (res) {
                      if (res && res.ret === 0) {
                        var payload = { ticket: res.ticket, randstr: res.randstr, txappid: TXAPPID };
                        var vc = 'KGCodeTX|' + JSON.stringify(payload);
                        NativeBridge.postMessage(vc);
                      } else {
                        NativeBridge.postMessage('ERR:ret=' + (res ? res.ret : 'null'));
                      }
                    }, { type: '', showHeader: false });
                    c.show();
                  } catch (e) {
                    NativeBridge.postMessage('ERR:boot:' + e.message);
                  }
                };
                s.onerror = function () { NativeBridge.postMessage('ERR:load TCaptcha.js failed'); };
                document.head.appendChild(s);
              }
              window.addEventListener('load', boot);
            </script>
        </body>
        </html>
        ''';
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('关闭'),
                  ),
                  const Spacer(),
                  Text('安全验证',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: theme.text)),
                  const Spacer(),
                  const SizedBox(width: 64),
                ],
              ),
            ),
            Expanded(child: WebViewWidget(controller: _controller)),
            SizedBox(
              height: 48,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(_status,
                      style:
                          TextStyle(fontSize: 11, color: theme.textMuted)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
