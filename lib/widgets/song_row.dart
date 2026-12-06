import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/song.dart';
import '../player/player_store.dart';
import '../theme/app_theme.dart';
import 'remote_image.dart';

/// 歌曲行，对齐安卓 `ui/SongRow.kt`。
class SongRow extends StatelessWidget {
  final Song song;
  final int? index;
  final bool isCurrent;
  final VoidCallback onTap;

  const SongRow({
    super.key,
    required this.song,
    this.index,
    required this.isCurrent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.watch<PlayerStore>();
    // 只显示「这首实测播到的档位」：当前曲取实时值，其余行取缓存记录。
    // 没有记录就不挂标签——以前统一写死所选档位（Hi-Res），
    // 切歌后标签从「无损 16bit」跳回「Hi-Res」，看着就像掉音质。
    final qualityLabel = isCurrent && store.nowPlayingText.isNotEmpty
        ? store.nowPlayingText
        : store.labelFor(song);
    return InkWell(
      onTap: onTap,
      child: Container(
        color: isCurrent ? theme.primary.withValues(alpha: 0.1) : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          children: [
            if (index != null)
              SizedBox(
                width: 20,
                child: Text(
                  '${index! + 1}',
                  style: TextStyle(fontSize: 12, color: theme.textFaint),
                ),
              ),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 50,
                height: 50,
                child: RemoteImage(url: song.picURL, placeholderSize: 18),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          song.name,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: isCurrent ? theme.primary : theme.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (qualityLabel.isNotEmpty) ...[
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: theme.primary.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            qualityLabel,
                            style: TextStyle(fontSize: 9, color: theme.primary),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    song.artist,
                    style: TextStyle(fontSize: 12, color: theme.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 100),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    song.durationText,
                    style: TextStyle(fontSize: 12, color: theme.textMuted),
                  ),
                  if (song.album.isNotEmpty)
                    Text(
                      song.album,
                      style: TextStyle(fontSize: 11, color: theme.textFaint),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
