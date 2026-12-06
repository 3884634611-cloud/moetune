import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'kugou_crypto.dart';
import 'kugou_signed.dart';

/// 风控 SSA 行为指纹生成，对齐安卓 `net/RiskFingerprint.kt`。
/// 生成 sid（RSA-OAEP 加密的随机 AES key）与 edt（AES-CBC 加密的行为明文），
/// 供 /v4/verify_user_info 提交。纯 Dart 复刻，不依赖 WASM / WebView。
class RiskFingerprint {
  RiskFingerprint._();

  static final Random _rnd = Random.secure();

  static int _ri(int min, int max) => min + _rnd.nextInt(max - min + 1);

  // MARK: - 事件格式化（对齐 f3/f5/f6/fs3/fs5/fs6）

  static String _f3(int t, int i, int x, int y) => '3,$t,$i,$x,$y';
  static String _f5(int t, int i) => '5,$t,$i';
  static String _f6(int t, int i, int x, int y) => '6,$t,$i,$x,$y';
  static String _fs3(int s, int i, int x, int y) => '3,$s,$i,$x,$y';
  static String _fs5(int s, int i) => '5,$s,$i';
  static String _fs6(int s, int i, int x, int y) => '6,$s,$i,$x,$y';

  /// 三阶贝塞尔鼠标路径，带手抖抖动（对齐 bezierPath）。
  static List<List<double>> _bezierPath(
      int sx, int sy, int ex, int ey, int n) {
    final c1x = sx + (ex - sx) * 0.3 + _ri(-80, 80);
    final c1y = sy + (ey - sy) * 0.2 + _ri(-60, 60);
    final c2x = sx + (ex - sx) * 0.7 + _ri(-60, 60);
    final c2y = sy + (ey - sy) * 0.8 + _ri(-40, 40);
    final pts = <List<double>>[];
    for (int i = 0; i <= n; i++) {
      final t = i / n;
      final u = 1 - t;
      final x = u * u * u * sx +
          3 * u * u * t * c1x +
          3 * u * t * t * c2x +
          t * t * t * ex;
      final y = u * u * u * sy +
          3 * u * u * t * c1y +
          3 * u * t * t * c2y +
          t * t * t * ey;
      final jitter = max(0.5, 3 - t * 2.5);
      pts.add([
        x + (_rnd.nextDouble() - 0.5) * jitter,
        y + (_rnd.nextDouble() - 0.5) * jitter,
      ]);
    }
    return pts;
  }

  /// 行为事件串（对齐 generateEDTData）。
  static String _edtData(
      int startX, int startY, int endX, int endY, int mousePoints) {
    final sentinel = 0xffffffff - _ri(0, 19);
    final entries = <String>[];
    var ts = 0;
    var ei = 0;

    entries.add(_f5(0, 0));
    entries.add(_fs5(sentinel, 0));
    entries.add(_f5(0, 0));
    entries.add(_fs5(sentinel, 0));

    ts += _ri(5, 20);
    entries.add(_f6(ts, ei, 750, 500));
    entries.add(_fs6(sentinel, ei, 750, 500));
    ei++;

    for (int i = 0; i < 3; i++) {
      ts += _ri(80, 600);
      entries.add(_f5(ts, ei));
      entries.add(_fs5(sentinel, ei));
      ei++;
    }

    final path = _bezierPath(startX, startY, endX, endY, mousePoints);
    var si = 0;
    for (int j = 0; j < path.length; j++) {
      final p = path[j];
      ts += _ri(8, 50);
      final px = p[0].round();
      final py = p[1].round();
      entries.add(_f3(ts, si, px, py));
      entries.add(_fs3(sentinel, si, px, py));
      if (j > 0 && j % 12 == 0) {
        ts += _ri(20, 60);
        entries.add(_f5(ts, ei));
        entries.add(_fs5(sentinel, ei));
        ei++;
      }
      si = (si + 1) % 2;
    }

    ts += _ri(5, 30);
    entries.add(_f3(ts, 1, endX + _ri(-5, 5), endY + _ri(-5, 5)));
    entries.add(_fs3(sentinel, 1, endX, endY));

    return entries.join(':');
  }

  /// 生成 sid/edt；加密失败返回 null。设备指纹取自 KugouSigned 种子。
  static SidEdt? generate() {
    final points = _ri(30, 60);
    final startX = _ri(200, 600);
    final startY = _ri(200, 500);
    final endX = _ri(500, 700);
    final endY = _ri(80, 150);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final data = _edtData(startX, startY, endX, endY, points);

    final plain = 'mid=${KugouSigned.mid};userid=${KugouSigned.userid}'
        ';dfid=${KugouSigned.dfid};webgl=${KugouSigned.webgl};webdriver=0'
        ';ts=$ts;data=$data';

    // 对齐 generate_simulate.js：key = MD5(随机16串) 的前 16 个 hex 字符，
    // 按 UTF-8 作 16 字节 AES key。
    final keyStr = KugouCrypto.md5Hex(KugouCrypto.randomKey(16)).substring(0, 16);
    final aesKey = Uint8List.fromList(utf8.encode(keyStr));
    final edtHex = KugouCrypto.aesCbcRaw(aesKey, KugouCrypto.riskIv, plain);
    if (edtHex == null) return null;
    final sidHex = KugouCrypto.rsaOaepEncrypt(aesKey, KugouCrypto.riskSpkiHex);
    if (sidHex == null) return null;

    return SidEdt(
      sid: KugouCrypto.hexToBase64(sidHex),
      edt: KugouCrypto.hexToBase64(edtHex),
    );
  }
}

class SidEdt {
  final String sid;
  final String edt;
  const SidEdt({required this.sid, required this.edt});
}
