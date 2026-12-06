import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_quality.dart';
import '../player/player_store.dart';
import '../theme/app_theme.dart';

/// 音质胶囊：显示当前实际品质，点开弹四档选择 +「音质诊断」。
///
/// 诊断项用来区分「这首本身没有 24bit」和「这次请求被降级」：
/// 掉音质时看一眼取址过程 / 回包 hash / FLAC 头位深就知道原因。
class QualityChip extends StatelessWidget {
  const QualityChip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.watch<PlayerStore>();
    final label = store.nowPlayingText.isEmpty ? store.quality.title : store.nowPlayingText;

    return PopupMenuButton<String>(
      onSelected: (v) {
        if (v == 'diag') {
          _showDiagnostic(context);
          return;
        }
        final q = AudioQuality.values.firstWhere(
          (e) => e.name == v,
          orElse: () => store.quality,
        );
        context.read<PlayerStore>().selectQuality(q);
      },
      itemBuilder: (_) => [
        ...AudioQuality.values.map((q) {
          final selected = store.quality == q;
          return PopupMenuItem<String>(
            value: q.name,
            child: Text('${q.title} · ${q.detail}${selected ? '  ✓' : ''}'),
          );
        }),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: 'diag',
          child: Text('音质诊断 · 这次走的哪一档'),
        ),
      ],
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

  void _showDiagnostic(BuildContext context) {
    final text = context.read<PlayerStore>().diagnosticText;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('音质诊断'),
        content: SingleChildScrollView(
          child: SelectableText(
            text,
            style: const TextStyle(fontSize: 12, height: 1.6),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: text));
              Navigator.of(ctx).pop();
            },
            child: const Text('复制'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}