import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_source.dart';
import '../net/kugou_auth.dart';
import '../net/kugou_daily.dart';
import '../net/kugou_favorites.dart';
import '../net/kugou_playlists.dart';
import '../player/download_store.dart';
import '../player/playlist_store.dart';
import '../player/player_store.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/mini_player.dart';
import '../widgets/remote_image.dart';
import 'download_dirs_page.dart';
import 'local_playlist_detail_page.dart';
import 'login_page.dart';

/// 音乐库页：音质网格 + 收藏 + 已下载，对齐安卓 `ui/LibraryScreen.kt`。
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<PlayerStore>();
    final download = context.watch<DownloadStore>();
    final plStore = context.watch<PlaylistStore>();
    final theme = context.watch<AppTheme>();

    if (!plStore.cloudLoaded && KugouPlaylists.loggedIn()) {
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => plStore.syncFromCloud());
    }
    if (KugouPlaylists.loggedIn()) {
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => store.syncFavoritesFromCloud());
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionTitle(text: '音源'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                for (final src in AppSource.values)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: src == AppSource.values.first ? 0 : 5,
                        right: src == AppSource.values.last ? 0 : 5,
                      ),
                      child: GestureDetector(
                        onTap: () => context.read<PlayerStore>().selectSource(src),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
                          decoration: BoxDecoration(
                            color: store.source == src ? theme.primary : theme.card,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: store.source == src ? theme.primary : theme.border,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            src.title,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: store.source == src ? Colors.white : theme.text,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              store.source.note,
              style: TextStyle(fontSize: 11, color: theme.textFaint),
            ),
          ),
          const SizedBox(height: 6),
          const SectionTitle(text: '酷狗账号'),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: _KugouAccountCard(),
          ),
          const SectionTitle(text: '音质'),
          QualitySettingsCard(
            playSelection: store.quality,
            downloadSelection: download.quality,
            onPlaySelect: (q) => context.read<PlayerStore>().selectQuality(q),
            onDownloadSelect: (q) => context.read<DownloadStore>().setQuality(q),
          ),
          const SectionTitle(text: '下载目录'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: GestureDetector(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const DownloadDirsPage()),
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: theme.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: theme.border),
                ),
                child: Row(
                  children: [
                    Icon(Icons.folder_open, size: 20, color: theme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            download.usingDefaultDir ? '应用内目录（默认）' : '自定义目录',
                            style: TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600, color: theme.text),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            download.currentDirPath,
                            style: TextStyle(fontSize: 10, color: theme.textMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    Text('管理', style: TextStyle(fontSize: 12, color: theme.primary)),
                    Icon(Icons.chevron_right, size: 18, color: theme.textFaint),
                  ],
                ),
              ),
            ),
          ),
          if (download.batchRunning)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 12, 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${download.batchText}${(download.lastMessage ?? '').isEmpty ? '' : ' · ${download.lastMessage}'}',
                          style: TextStyle(fontSize: 11, color: theme.primary, fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: () => context.read<DownloadStore>().cancelBatch(),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text('取消剩余', style: TextStyle(fontSize: 11, color: theme.textMuted)),
                      ),
                    ],
                  ),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(50),
                    child: LinearProgressIndicator(
                      minHeight: 4,
                      value: download.batchTotal > 0
                          ? (download.batchDone / download.batchTotal).clamp(0.0, 1.0)
                          : null,
                      backgroundColor: theme.border,
                      color: theme.primary,
                    ),
                  ),
                ],
              ),
            )
          else if ((download.lastMessage ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
              child: Text(
                download.lastMessage!,
                style: TextStyle(fontSize: 11, color: theme.textMuted),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          SectionTitle(text: '我的歌单 · ${plStore.playlists.length}'),
          if (KugouPlaylists.loggedIn())
            GestureDetector(
              onTap: () {
                context.read<PlaylistStore>().syncFromCloud(force: true);
                context.read<PlayerStore>().syncFavoritesFromCloud(force: true);
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 12, 4),
                child: Text(
                  '云端同步：${plStore.syncStatus.isEmpty ? '待同步' : plStore.syncStatus}'
                  '${KugouFavorites.favNote.isEmpty ? '' : ' · 收藏 ${KugouFavorites.favNote}'}'
                  '\n点了没同步过来？点这一行重试',
                  style: TextStyle(fontSize: 10, color: theme.textFaint),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          if (plStore.playlists.isEmpty)
            const EmptyBlock(text: '暂无歌单', detail: '在播放页点添加到歌单可新建')
          else
            for (final pl in plStore.playlists)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: GestureDetector(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => LocalPlaylistDetailPage(playlistId: pl.id),
                    ),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: SizedBox(
                          width: 50,
                          height: 50,
                          child: RemoteImage(url: pl.cover, placeholderSize: 18),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    pl.name,
                                    style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: theme.text),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (pl.isCloud)
                                  Container(
                                    margin: const EdgeInsets.only(left: 6),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: theme.primary.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text('云端',
                                        style: TextStyle(
                                            fontSize: 10, color: theme.primary)),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${pl.cloudCount > 0 ? pl.cloudCount : pl.songs.length} 首',
                              style: TextStyle(fontSize: 11, color: theme.textMuted),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right, color: theme.textFaint),
                    ],
                  ),
                ),
              ),
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 16, top: 8, bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '我的收藏 · ${store.favorites.length}',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: theme.text),
                  ),
                ),
                if (store.favorites.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      download.downloadBatch(store.favorites);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('已加入批量下载（${download.quality.title}）· 共 ${store.favorites.length} 首'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    },
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.download_outlined, size: 14, color: theme.primary),
                        const SizedBox(width: 3),
                        Text('批量下载收藏', style: TextStyle(fontSize: 12, color: theme.primary)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (store.favorites.isEmpty)
            const EmptyBlock(text: '暂无收藏', detail: '在播放页右上角点心形即可收藏')
          else
            SongList(
              songs: store.favorites,
              onPlay: (i) => context.read<PlayerStore>().play(store.favorites, i),
            ),
          SectionTitle(text: '已下载 · ${download.items.length}'),
          if (download.items.isEmpty)
            const EmptyBlock(text: '暂无下载', detail: '播放页点下载按钮保存；可先在下载目录里选 U 盘')
          else
            for (final item in download.items)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: SizedBox(
                        width: 50,
                        height: 50,
                        child: RemoteImage(url: item.song.picURL, placeholderSize: 18),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item.song.name,
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: theme.text),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            item.detailText,
                            style: TextStyle(fontSize: 11, color: theme.textMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => download.remove(item),
                      child: Text('删除', style: TextStyle(color: theme.primary)),
                    ),
                  ],
                ),
              ),
          const MiniPlayerSpacer(),
          SizedBox(height: MediaQuery.of(context).padding.bottom + 8),
        ],
      ),
    );
  }
}

/// 酷狗账号卡片：展示自动登录状态、每日签到进度与 VIP 到期，并提供手动补签。
class _KugouAccountCard extends StatefulWidget {
  const _KugouAccountCard();

  @override
  State<_KugouAccountCard> createState() => _KugouAccountCardState();
}

class _KugouAccountCardState extends State<_KugouAccountCard> {
  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    KugouAuth.addListener(_changed);
    KugouDaily.I.addListener(_changed);
  }

  @override
  void dispose() {
    KugouAuth.removeListener(_changed);
    KugouDaily.I.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final logged = KugouAuth.loggedIn;
    final daily = KugouDaily.I;
    final nick = KugouAuth.nickname.isNotEmpty ? KugouAuth.nickname : '酷狗账号';
    final title = logged ? '已自动登录 · $nick' : '未登录 · 点此登录';
    final uid = KugouAuth.useridText;
    final level = KugouAuth.levelText == '—' ? '' : KugouAuth.levelText;
    final parts = <String>[
      if (logged && uid.isNotEmpty) 'UID $uid',
      if (logged && level.isNotEmpty) level,
    ];
    final sub = logged
        ? (parts.isEmpty ? '启动自动签到领 VIP' : parts.join(' · '))
        : '登录一次，之后自动签到领 VIP';
    final canSign = logged && !daily.running && !daily.completedToday;
    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const LoginPage()),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: theme.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.border),
        ),
        child: Row(
          children: [
            Icon(Icons.headphones,
                size: 20, color: logged ? theme.primary : theme.textFaint),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: logged ? theme.text : theme.primary)),
                  const SizedBox(height: 3),
                  Text(sub,
                      style: TextStyle(fontSize: 11, color: theme.textMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(
                    daily.statusText,
                    style: TextStyle(
                      fontSize: 11,
                      color: daily.completedToday
                          ? theme.primary
                          : theme.textMuted,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (logged && daily.vipEnd.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'VIP 到期 ${daily.vipEnd}',
                      style: TextStyle(fontSize: 11, color: theme.textMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            if (logged)
              GestureDetector(
                onTap: canSign ? () => daily.runNow() : null,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: canSign
                        ? theme.primary.withValues(alpha: 0.12)
                        : theme.card,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: canSign ? theme.primary : theme.border),
                  ),
                  child: Text(
                    daily.running
                        ? '签到中'
                        : daily.completedToday
                            ? '已签到'
                            : '立即签到',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: canSign ? theme.primary : theme.textFaint,
                    ),
                  ),
                ),
              )
            else
              Icon(Icons.chevron_right, color: theme.textFaint),
          ],
        ),
      ),
    );
  }
}
