import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audio_quality.dart';
import '../models/song.dart';
import '../player/player_store.dart';
import '../theme/app_theme.dart';
import 'song_row.dart';

/// 公共组件集合，对齐安卓 `ui/Shared.kt`、`ui/QualityChip.kt` 网格部分。

/// 歌曲列表：行内按当前播放高亮。
class SongList extends StatelessWidget {
  final List<Song> songs;
  final void Function(int index) onPlay;
  const SongList({super.key, required this.songs, required this.onPlay});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<PlayerStore>();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < songs.length; i++)
          SongRow(
            song: songs[i],
            index: i,
            isCurrent: store.current?.id == songs[i].id,
            onTap: () => onPlay(i),
          ),
      ],
    );
  }
}

/// 居中加载指示器。
class LoadingBlock extends StatelessWidget {
  const LoadingBlock({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return Padding(
      padding: const EdgeInsets.only(top: 30),
      child: Center(child: CircularProgressIndicator(color: theme.primary)),
    );
  }
}

/// 空态提示，detail 可选。
class EmptyBlock extends StatelessWidget {
  final String text;
  final String detail;
  const EmptyBlock({super.key, required this.text, this.detail = ''});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return Padding(
      padding: const EdgeInsets.only(top: 30, left: 30, right: 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(text, style: TextStyle(fontSize: 12, color: theme.textFaint)),
          if (detail.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              detail,
              style: TextStyle(fontSize: 10, color: theme.textFaint),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}

/// 区块标题。
class SectionTitle extends StatelessWidget {
  final String text;
  const SectionTitle({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        text,
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: theme.text),
      ),
    );
  }
}

/// 弹出主题色选择小菜单：粉 / 淡蓝 / 天青，供顶栏标题等入口调用。
Future<void> showThemeColorMenu(BuildContext context) async {
  final theme = context.read<AppTheme>();
  final box = context.findRenderObject() as RenderBox?;
  final topLeft = box?.localToGlobal(Offset.zero) ?? Offset.zero;
  final size = box?.size ?? const Size(0, 0);
  final rect = topLeft & size;
  final selected = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(
      rect,
      Offset.zero & MediaQuery.of(context).size,
    ),
    color: theme.card,
    elevation: 4,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    items: [
      for (final s in AppTheme.schemes)
        PopupMenuItem<String>(
          value: s.id,
          height: 40,
          child: Row(
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: s.primary,
                ),
              ),
              const SizedBox(width: 10),
              Text(s.label, style: TextStyle(fontSize: 13, color: theme.text)),
              const Spacer(),
              if (theme.colorId == s.id)
                Icon(Icons.check, size: 16, color: theme.primary),
            ],
          ),
        ),
      const PopupMenuDivider(),
      _brightnessItem(theme, ThemeBrightnessMode.light, '浅色', Icons.light_mode_outlined),
      _brightnessItem(theme, ThemeBrightnessMode.dark, '深色', Icons.dark_mode_outlined),
      _brightnessItem(theme, ThemeBrightnessMode.system, '跟随系统', Icons.brightness_auto_outlined),
    ],
  );
  if (selected == null) return;
  if (selected.startsWith('brightness:')) {
    final name = selected.substring('brightness:'.length);
    theme.applyBrightnessMode(ThemeBrightnessMode.values.firstWhere(
      (e) => e.name == name,
      orElse: () => ThemeBrightnessMode.system,
    ));
  } else {
    theme.apply(selected);
  }
}

/// 主题菜单里的亮度项：浅色 / 深色 / 跟随系统。
PopupMenuItem<String> _brightnessItem(
  AppTheme theme,
  ThemeBrightnessMode mode,
  String label,
  IconData icon,
) {
  return PopupMenuItem<String>(
    value: 'brightness:${mode.name}',
    height: 40,
    child: Row(
      children: [
        Icon(icon, size: 18, color: theme.primary),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(fontSize: 13, color: theme.text)),
        const Spacer(),
        if (theme.brightnessMode == mode)
          Icon(Icons.check, size: 16, color: theme.primary),
      ],
    ),
  );
}

/// 顶栏圆形账号钮：主题色底 + 白色首字，未登录显示 M。
class AccountAvatar extends StatelessWidget {
  final VoidCallback onClick;
  const AccountAvatar({super.key, required this.onClick});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return GestureDetector(
      onTap: onClick,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(shape: BoxShape.circle, color: theme.primary),
        alignment: Alignment.center,
        child: const Text(
          'M',
          style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}

/// 首页双入口卡（每日推荐 / 猜你喜欢）。
class HomeEntryCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color tint;
  final Color bg;
  final VoidCallback onClick;
  const HomeEntryCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tint,
    required this.bg,
    required this.onClick,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return Expanded(
      child: GestureDetector(
        onTap: onClick,
        child: Container(
          height: 62,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: tint.withValues(alpha: 0.28)),
            boxShadow: [BoxShadow(color: theme.shadow, blurRadius: 2)],
          ),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(shape: BoxShape.circle, color: theme.card),
                alignment: Alignment.center,
                child: Icon(icon, size: 16, color: tint),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.text)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 10, color: theme.textMuted)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 音质选择网格：四档等宽卡片。
class QualityGrid extends StatelessWidget {
  final AudioQuality selection;
  final void Function(AudioQuality) onSelect;
  const QualityGrid({super.key, required this.selection, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final q in AudioQuality.values)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    left: q == AudioQuality.values.first ? 0 : 5,
                    right: q == AudioQuality.values.last ? 0 : 5,
                  ),
                  child: GestureDetector(
                    onTap: () => onSelect(q),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
                      decoration: BoxDecoration(
                        color: selection == q ? theme.primary : theme.card,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selection == q ? theme.primary : theme.border,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            q.title,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: selection == q ? Colors.white : theme.text,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${q.detail} · ${q.format}',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w500,
                              color: selection == q
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : theme.textMuted.withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            selection.note,
            style: TextStyle(fontSize: 11, color: theme.textFaint),
          ),
        ),
      ],
    );
  }
}

/// 音质设置卡：把「播放音质」和「下载音质」合并成两条紧凑分段按钮，避免两个相同网格重复占屏。
class QualitySettingsCard extends StatelessWidget {
  final AudioQuality playSelection;
  final AudioQuality downloadSelection;
  final void Function(AudioQuality) onPlaySelect;
  final void Function(AudioQuality) onDownloadSelect;
  const QualitySettingsCard({
    super.key,
    required this.playSelection,
    required this.downloadSelection,
    required this.onPlaySelect,
    required this.onDownloadSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 9),
        decoration: BoxDecoration(
          color: theme.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _qualityRow(
              theme,
              label: '播放',
              hint: '在线试听',
              selection: playSelection,
              onPick: onPlaySelect,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Divider(height: 1, color: theme.border),
            ),
            _qualityRow(
              theme,
              label: '下载',
              hint: '保存本地',
              selection: downloadSelection,
              onPick: onDownloadSelect,
            ),
            const SizedBox(height: 8),
            Text(
              '播放 ${playSelection.title} · ${playSelection.detail} ${playSelection.format}　｜　下载 ${downloadSelection.title} · ${downloadSelection.detail} ${downloadSelection.format}',
              style: TextStyle(fontSize: 10, color: theme.textFaint),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _qualityRow(
    AppTheme theme, {
    required String label,
    required String hint,
    required AudioQuality selection,
    required void Function(AudioQuality) onPick,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 38,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: theme.text)),
              const SizedBox(height: 1),
              Text(hint, style: TextStyle(fontSize: 9, color: theme.textFaint)),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Row(
            children: [
              for (final q in AudioQuality.values)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: q == AudioQuality.values.first ? 0 : 4,
                      right: q == AudioQuality.values.last ? 0 : 4,
                    ),
                    child: GestureDetector(
                      onTap: () => onPick(q),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                        decoration: BoxDecoration(
                          color: selection == q ? theme.primary : theme.bg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selection == q ? theme.primary : theme.border,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              q.title,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: selection == q ? Colors.white : theme.text,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              '${q.detail} · ${q.format}',
                              style: TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w500,
                                color: selection == q
                                    ? Colors.white.withValues(alpha: 0.85)
                                    : theme.textMuted.withValues(alpha: 0.75),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
