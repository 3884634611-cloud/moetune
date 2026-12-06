import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../player/player_store.dart';
import '../theme/app_theme.dart';
import 'player_panel.dart';
import 'quality_chip.dart';
import 'remote_image.dart';

/// 底部迷你播放栏，对齐安卓 `ui/MiniPlayer.kt`。
/// 点封面 / 标题区展开面板；垂直拖拽跟手驱动 [panelController] 展开 / 收起。
class MiniPlayer extends StatefulWidget {
  final VoidCallback? onExpand;
  final AnimationController? panelController;

  const MiniPlayer({super.key, this.onExpand, this.panelController});

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer>
    with PanelDragHandler<MiniPlayer> {
  @override
  AnimationController? get panelController => widget.panelController;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.watch<PlayerStore>();
    if (!store.hasCurrent) return const SizedBox.shrink();

    final percent = store.duration > 0
        ? (store.progress / store.duration).clamp(0.0, 1.0)
        : 0.0;
    final song = store.current!;
    final subtitle = store.errorText ?? song.artist;

    return SafeArea(
      top: false,
      left: false,
      right: false,
      bottom: false,
      child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: onPanelDragStart,
      onVerticalDragUpdate: onPanelDragUpdate,
      onVerticalDragEnd: onPanelDragEnd,
      child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 3,
          child: Stack(
            children: [
              Container(color: theme.secondary, width: double.infinity),
              FractionallySizedBox(
                widthFactor: percent,
                child: Container(color: theme.primary),
              ),
            ],
          ),
        ),
        InkWell(
          onTap: widget.onExpand,
          child: Container(
            color: theme.card,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    width: 46,
                    height: 46,
                    child: RemoteImage(url: song.picURL, placeholderSize: 22),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        song.name,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: theme.text,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11,
                          color: store.errorText != null ? theme.primary : theme.textMuted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const QualityChip(),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: store.prev,
                  icon: Icon(Icons.skip_previous, color: theme.text, size: 22),
                ),
                _PlayButton(store: store),
                IconButton(
                  onPressed: store.next,
                  icon: Icon(Icons.skip_next, color: theme.text, size: 22),
                ),
              ],
            ),
          ),
        ),
      ],
        ),
      ),
    );
  }
}

/// 主播放按钮：粉色实心圆 + 投影 + 播放/暂停白图标。
class _PlayButton extends StatelessWidget {
  final PlayerStore store;
  const _PlayButton({required this.store});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: theme.primary,
        boxShadow: [
          BoxShadow(color: theme.shadow, blurRadius: 8, spreadRadius: 1),
        ],
      ),
      child: IconButton(
        onPressed: store.toggle,
        icon: Icon(
          store.isPlaying ? Icons.pause : Icons.play_arrow,
          color: Colors.white,
          size: 24,
        ),
      ),
    );
  }
}

/// 迷你栏底部占位：有当前曲时预留迷你栏高度，未播放时收起为 0，
/// 避免页面底部固定留白露出白块。内部自行监听播放状态，页面无需整体 watch。
class MiniPlayerSpacer extends StatelessWidget {
  final double height;
  const MiniPlayerSpacer({super.key, this.height = 64});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<PlayerStore>();
    return SizedBox(height: store.hasCurrent ? height : 0);
  }
}
