import 'package:dio/dio.dart';

import '../models/song.dart';
import 'http_client.dart';
import 'kugou_crypto.dart';

/// 酷狗分享短链。
///
/// 把单曲落地长链提交到短链服务 `t.service.kugou.com/app`，换取
/// `https://t1.kugou.com/xxxx` 短链；服务不可用时回退原始长链。
///
/// md5 对齐参考实现 `playlist_share_official.js`：
///   inner = md5(link)
///   md5   = md5('kgclientshare' + inner)
class KugouShare {
  static const String _shareUa =
      'Android9-1070-10597-18-0-Share-wifi';

  /// 单曲落地长链（PC SPA 壳，凭 hash + album_id 打开）。
  static String _longUrl(Song song) {
    final hash = (song.kugouHash ?? '').isNotEmpty
        ? song.kugouHash!
        : (song.kugouFlacHash ?? '');
    final buf = StringBuffer('https://www.kugou.com/song/?hash=');
    buf.write(Uri.encodeComponent(hash));
    final albumId = song.albumId;
    if (albumId != null && albumId.isNotEmpty) {
      buf.write('&album_id=');
      buf.write(Uri.encodeComponent(albumId));
    }
    return buf.toString();
  }

  /// 返回可分享的链接：优先短链，失败回退长链；无 hash 时返回空串。
  static Future<String> shareUrl(Song song) async {
    final hash = (song.kugouHash ?? '').isNotEmpty
        ? song.kugouHash!
        : (song.kugouFlacHash ?? '');
    if (hash.isEmpty) return '';

    final long = _longUrl(song);
    try {
      final inner = KugouCrypto.md5Hex(long);
      final md5 = KugouCrypto.md5Hex('kgclientshare$inner');
      final uri = Uri.http('t.service.kugou.com', '/app', {
        'caller': 'music',
        'url': long,
        'cmid': '5',
        'md5': md5,
      }).toString();

      final resp = await Http.client.get<dynamic>(
        uri,
        options: Options(
          headers: const {'User-Agent': _shareUa},
          responseType: ResponseType.plain,
        ),
      );
      final map = Http.parseMap(resp.data?.toString() ?? '');
      final data = map?['data'];
      if (map != null && map['status'] == 1 && data is String && data.isNotEmpty) {
        return data;
      }
    } catch (_) {
      // 短链服务异常时静默回退长链。
    }
    return long;
  }
}
