import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_quality.dart';
import '../player/player_store.dart';
import '../theme/app_theme.dart';

/// 音质胶囊：显示当前实际品质，点开弹四档选择，对齐安卓 `ui/QualityChip.kt`。
class QualityChip extends StatelessWidget {
  const QualityChip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.watch<PlayerStore>();
    final label = store.nowPlayingText.isEmpty ? store.quality.title : store.nowPlayingText;

    return PopupMenuButton<AudioQuality>(
      onSelected: (q) => context.read<PlayerStore>().selectQuality(q),
      itemBuilder: (_) => AudioQuality.values.map((q) {
        final selected = store.quality == q;
        return PopupMenuItem<AudioQuality>(
          value: q,
          child: Text('${q.title} · ${q.detail}${selected ? '  ✓' : ''}'),
        );
      }).toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: theme.primary.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(50),
        ),
        child: Text(
          '♪ $label',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: theme.primary,
          ),
          maxLines: 1,
        ),
      ),
    );
  }
}
