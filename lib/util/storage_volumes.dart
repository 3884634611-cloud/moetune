import 'dart:io';

import 'package:flutter/services.dart';

/// 一个可用的存储卷（内部存储 / U 盘 / SD 卡）。
class StorageVolume {
  final String path;
  final String label;
  final bool removable;
  final bool primary;
  final String uuid;

  const StorageVolume({
    required this.path,
    required this.label,
    required this.removable,
    required this.primary,
    this.uuid = '',
  });

  String get typeLabel => removable ? 'U 盘 / 外接存储' : (primary ? '内部存储' : '存储');
}

/// 通过原生 StorageManager 枚举已挂载存储卷；失败时退回扫描 /storage。
class StorageVolumes {
  StorageVolumes._();
  static const MethodChannel _ch = MethodChannel('cn.moetune.music/storage');

  static Future<List<StorageVolume>> list() async {
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('listVolumes');
      if (raw != null) {
        final out = <StorageVolume>[];
        for (final e in raw.whereType<Map>()) {
          final m = Map<String, dynamic>.from(e);
          final path = (m['path'] ?? '').toString();
          if (path.isEmpty) continue;
          out.add(StorageVolume(
            path: path,
            label: (m['label'] ?? '').toString().isEmpty ? '存储' : m['label'].toString(),
            removable: m['removable'] == true,
            primary: m['primary'] == true,
            uuid: (m['uuid'] ?? '').toString(),
          ));
        }
        if (out.isNotEmpty) return out;
      }
    } catch (_) {}
    return _fallback();
  }

  static Future<List<StorageVolume>> _fallback() async {
    final out = <StorageVolume>[];
    if (Platform.isAndroid) {
      const primary = '/storage/emulated/0';
      if (Directory(primary).existsSync()) {
        out.add(const StorageVolume(
          path: primary,
          label: '内部存储',
          removable: false,
          primary: true,
        ));
      }
      try {
        for (final e in Directory('/storage').listSync(followLinks: false)) {
          if (e is! Directory) continue;
          final name = e.path.split('/').last;
          if (name == 'emulated' || name == 'self' || name.startsWith('.')) continue;
          out.add(StorageVolume(
            path: e.path,
            label: name,
            removable: true,
            primary: false,
            uuid: name,
          ));
        }
      } catch (_) {}
    }
    return out;
  }
}
