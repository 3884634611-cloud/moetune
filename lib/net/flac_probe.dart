import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'http_client.dart';

/// FLAC 文件头（STREAMINFO）里读出来的真实音频参数。
///
/// 位深是判定 Hi-Res 唯一可靠的依据：酷狗同一首曲子里 24bit 文件的码率可以从
/// 796kbps 一直到 3032kbps，和 16bit 的 699~1411kbps 完全重叠，用码率反推必然出错。
class FlacInfo {
  final int bitsPerSample;
  final int sampleRate;
  final int channels;
  final double seconds;

  const FlacInfo({
    required this.bitsPerSample,
    required this.sampleRate,
    required this.channels,
    required this.seconds,
  });

  /// 24bit 或采样率高于 48k 都算 Hi-Res。
  bool get isHiRes => bitsPerSample >= 24 || sampleRate > 48000;

  String get sampleRateText {
    final khz = sampleRate / 1000.0;
    return khz == khz.roundToDouble()
        ? '${khz.round()}kHz'
        : '${khz.toStringAsFixed(1)}kHz';
  }

  /// 短标签：`24bit` / `16bit`，界面芯片只有一行字宽度。
  String get bitsText => '${bitsPerSample}bit';

  /// 诊断条用的完整描述：`24bit/48kHz/2ch`。
  String get fullText => '${bitsPerSample}bit/$sampleRateText/${channels}ch';
}

/// 读 FLAC 头判断真实位深 / 采样率。
///
/// 只取前 64KB（Range 请求），解析 `fLaC` 后的 STREAMINFO 块；
/// 结果按 URL 缓存，同一地址重复播放不再发请求。
class FlacProbe {
  static const int _headBytes = 64 * 1024;
  static final Map<String, FlacInfo?> _cache = {};

  static Future<FlacInfo?> read(String url) async {
    if (_cache.containsKey(url)) return _cache[url];
    final info = await _fetch(url);
    if (_cache.length > 120) _cache.clear();
    _cache[url] = info;
    return info;
  }

  static FlacInfo? cached(String url) => _cache[url];

  static Future<FlacInfo?> _fetch(String url) async {
    // 用 stream 读、够 64KB 就取消：万一个别 CDN 忽略 Range 回整文件，
    // 也不会把 40MB 的曲子整个拉下来。
    final buffer = BytesBuilder(copy: false);
    final cancel = CancelToken();
    try {
      final resp = await Http.client.get<ResponseBody>(
        url,
        options: Options(
          headers: {
            'Range': 'bytes=0-${_headBytes - 1}',
            'User-Agent': 'Mozilla/5.0',
          },
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(seconds: 8),
        ),
        cancelToken: cancel,
      );
      final stream = resp.data?.stream;
      if (stream == null) return null;
      await for (final chunk in stream) {
        buffer.add(chunk);
        if (buffer.length >= _headBytes) break;
      }
    } catch (_) {
      // 主动取消 / 超时会抛异常，已拿到的字节仍然可用。
    } finally {
      if (!cancel.isCancelled) cancel.cancel('enough');
    }
    final bytes = buffer.takeBytes();
    if (bytes.isEmpty) return null;
    return parse(bytes);
  }

  /// 纯解析，便于单测：输入文件头字节，返回 STREAMINFO。
  static FlacInfo? parse(Uint8List bytes) {
    final start = _indexOfMarker(bytes);
    if (start < 0 || bytes.length < start + 4 + 4 + 18) return null;
    final blockType = bytes[start + 4] & 0x7f;
    if (blockType != 0) return null; // 第一个块必须是 STREAMINFO
    final length = (bytes[start + 5] << 16) | (bytes[start + 6] << 8) | bytes[start + 7];
    if (length < 18) return null;
    final p = start + 8;
    if (bytes.length < p + 18) return null;

    var bitPos = p * 8 + 80; // 跳过 min/max block size、min/max frame size（16+16+24+24）
    final sampleRate = _readBits(bytes, bitPos, 20);
    bitPos += 20;
    final channels = _readBits(bytes, bitPos, 3) + 1;
    bitPos += 3;
    final bitsPerSample = _readBits(bytes, bitPos, 5) + 1;
    bitPos += 5;
    final totalSamples = _readBits(bytes, bitPos, 36);
    if (sampleRate <= 0) return null;
    return FlacInfo(
      bitsPerSample: bitsPerSample,
      sampleRate: sampleRate,
      channels: channels,
      seconds: totalSamples / sampleRate,
    );
  }

  static int _indexOfMarker(Uint8List b) {
    final limit = b.length < 4096 ? b.length - 4 : 4096;
    for (var i = 0; i <= limit; i++) {
      if (b[i] == 0x66 && b[i + 1] == 0x4C && b[i + 2] == 0x61 && b[i + 3] == 0x43) {
        return i; // "fLaC"
      }
    }
    return -1;
  }

  static int _readBits(Uint8List bytes, int bitOffset, int bitCount) {
    var value = 0;
    for (var i = 0; i < bitCount; i++) {
      final pos = bitOffset + i;
      final byte = bytes[pos >> 3];
      final bit = (byte >> (7 - (pos & 7))) & 1;
      value = (value << 1) | bit;
    }
    return value;
  }
}