import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/song.dart';
import '../net/kugou_playlists.dart';
import '../player/download_store.dart';
import '../player/player_store.dart';
import '../player/playlist_store.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/mini_player.dart';
import '../widgets/player_scope.dart';
import '../widgets/remote_image.dart';

/// 歌单详情：曲目读 [PlaylistStore]；云端歌单进入时按需拉取曲目回填。
class LocalPlaylistDetailPage extends StatefulWidget {
  final String playlistId;
  const LocalPlaylistDetailPage({super.key, required this.playlistId});

  @override
  State<LocalPlaylistDetailPage> createState() =>
      _LocalPlaylistDetailPageState();
}

class _LocalPlaylistDetailPageState extends State<LocalPlaylistDetailPage> {
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadCloud());
  }

  Future<void> _maybeLoadCloud() async {
    final plStore = context.read<PlaylistStore>();
    final pl = plStore.byId(widget.playlistId);
    if (pl == null || !pl.isCloud || pl.songs.isNotEmpty) return;
    setState(() => _loading = true);
    final tracks = await KugouPlaylists.fetchTracks(pl.cloudListid);
    if (!mounted) return;
    if (tracks != null) plStore.attachTracks(pl.id, tracks);
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.read<PlayerStore>();
    final plStore = context.watch<PlaylistStore>();
    final download = context.watch<DownloadStore>();
    final pl = plStore.byId(widget.playlistId);

    if (pl == null) {
      return Scaffold(
        backgroundColor: theme.bg,
        body: const SafeArea(child: EmptyBlock(text: '歌单不存在或已删除')),
      );
    }
    final songs = pl.songs;

    return Scaffold(
      backgroundColor: theme.bg,
      body: PlayerScope(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 12, bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.arrow_back, color: theme.text, size: 24),
                    ),
                    Text('歌单详情',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: theme.text)),
                    if (pl.isCloud)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: theme.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text('云端',
                              style: TextStyle(fontSize: 10, color: theme.primary)),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 84,
                          height: 84,
                          child: RemoteImage(url: pl.cover, placeholderSize: 26),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              pl.name,
                              style: TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.bold, color: theme.text),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '${songs.length} 首',
                              style: TextStyle(fontSize: 11, color: theme.textMuted),
                            ),
                          ],
                        ),
                      ),
                      if (songs.isNotEmpty)
                        GestureDetector(
                          onTap: () => store.play(songs, 0),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            decoration: BoxDecoration(
                              color: theme.primary,
                              borderRadius: BorderRadius.circular(50),
                            ),
                            child: const Text('播放全部',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white)),
                          ),
                        ),
                    ],
                  ),
                ),
                if (songs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: () {
                            download.downloadBatch(songs);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已加入批量下载（${download.quality.title}）· 可在音乐库查看进度'),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.download_outlined, size: 15, color: theme.primary),
                              const SizedBox(width: 4),
                              Text(
                                '批量下载本歌单（${songs.length} 首）',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.primary),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        if (download.batchRunning)
                          Expanded(
                            child: Text(
                              download.batchText,
                              style: TextStyle(fontSize: 10, color: theme.textMuted),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
                  ),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (songs.isEmpty)
                  const EmptyBlock(text: '这个歌单还没有歌曲', detail: '在播放页点添加到歌单加入')
                else
                  for (var i = 0; i < songs.length; i++)
                    _SongRow(
                      theme: theme,
                      song: songs[i],
                      index: i,
                      isCurrent: store.current?.id == songs[i].id,
                      onTap: () => store.play(songs, i),
                      onRemove: () => plStore.removeSong(pl.id, songs[i]),
                    ),
                const MiniPlayerSpacer(),
                SizedBox(height: MediaQuery.of(context).padding.bottom + 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SongRow extends StatelessWidget {
  final AppTheme theme;
  final Song song;
  final int index;
  final bool isCurrent;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _SongRow({
    required this.theme,
    required this.song,
    required this.index,
    required this.isCurrent,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        color: isCurrent ? theme.primary.withValues(alpha: 0.1) : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 20,
              child: Text('${index + 1}',
                  style: TextStyle(fontSize: 12, color: theme.textFaint)),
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
                  Text(
                    song.name,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: isCurrent ? theme.primary : theme.text),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
            IconButton(
              tooltip: '移出歌单',
              onPressed: onRemove,
              icon: Icon(Icons.remove_circle_outline, color: theme.textFaint, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}
