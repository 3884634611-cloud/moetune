import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../net/kugou_playlists.dart';
import '../player/download_store.dart';
import '../player/playlist_store.dart';
import '../player/player_store.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/mini_player.dart';
import '../widgets/remote_image.dart';
import 'local_playlist_detail_page.dart';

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
          const SectionTitle(text: '音质'),
          QualityGrid(
            selection: store.quality,
            onSelect: (q) => context.read<PlayerStore>().selectQuality(q),
          ),
          SectionTitle(text: '我的歌单 · ${plStore.playlists.length}'),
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
          SectionTitle(text: '我的收藏 · ${store.favorites.length}'),
          if (store.favorites.isEmpty)
            const EmptyBlock(text: '暂无收藏', detail: '在播放页右上角点心形即可收藏')
          else
            SongList(
              songs: store.favorites,
              onPlay: (i) => context.read<PlayerStore>().play(store.favorites, i),
            ),
          SectionTitle(text: '已下载 · ${download.items.length}'),
          if (download.items.isEmpty)
            const EmptyBlock(text: '暂无下载', detail: '播放页点下载按钮可保存到本地')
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
