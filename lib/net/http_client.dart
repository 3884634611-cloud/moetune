import 'dart:convert';

import 'package:dio/dio.dart';

/// 全局 dio 客户端，对齐安卓 `net/Http.kt` 超时基线（连接 10s / 读 15s / 写 10s）。
class Http {
  static final Dio client = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
    sendTimeout: const Duration(seconds: 10),
    followRedirects: true,
    validateStatus: (_) => true,
  ));

  /// 把响应文本解析为 `Map<String, dynamic>?`，非 JSON 返回 null。
  static Map<String, dynamic>? parseMap(String text) {
    if (text.trim().isEmpty) return null;
    try {
      final v = jsonDecode(text);
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  static List<dynamic>? parseList(String text) {
    if (text.trim().isEmpty) return null;
    try {
      final v = jsonDecode(text);
      return v is List<dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }
}
