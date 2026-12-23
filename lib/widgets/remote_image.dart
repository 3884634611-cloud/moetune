import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/app_theme.dart';

/// 远程封面：http→https 纠正 + 占位音符，对齐安卓 `ui/RemoteImage.kt`。
class RemoteImage extends StatelessWidget {
  final String url;
  final double placeholderSize;
  const RemoteImage({super.key, required this.url, this.placeholderSize = 18});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    if (url.isEmpty) {
      return Container(
        color: theme.bgSecondary,
        alignment: Alignment.center,
        child: Text('♪', style: TextStyle(color: theme.secondary, fontSize: placeholderSize)),
      );
    }
    final https = url.startsWith('http://') ? url.replaceFirst('http://', 'https://') : url;
    return CachedNetworkImage(
      imageUrl: https,
      // 网易云 CDN 会按 UA 拦 Dart 默认 UA（403），统一带浏览器 UA。
      httpHeaders: const {'User-Agent': 'Mozilla/5.0'},
      fit: BoxFit.cover,
      placeholder: (_, __) => Container(color: theme.bgSecondary),
      errorWidget: (_, __, ___) => Container(
        color: theme.bgSecondary,
        alignment: Alignment.center,
        child: Text('♪', style: TextStyle(color: theme.secondary, fontSize: placeholderSize)),
      ),
    );
  }
}
