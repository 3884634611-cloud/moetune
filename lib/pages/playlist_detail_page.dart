import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/song.dart';
import '../net/kugou_api.dart';
import '../player/player_store.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/mini_player.dart';
import '../widgets/player_scope.dart';
import '../widgets/remote_image.dart';

/// 歌单详情页，对齐安卓 `ui/PlaylistDetailScreen.kt`。
class PlaylistDetailPage extends StatefulWidget {
  final Playlist playlist;
  const PlaylistDetailPage({super.key, required this.playlist});

  @override
  State<PlaylistDetailPage> createState() => _PlaylistDetailPageState();
}

class _PlaylistDetailPageState extends State<PlaylistDetailPage> {
  List<Song> _songs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await KugouAPI.playlistTracks(widget.playlist.gid);
    if (!mounted) return;
    setState(() {
      _songs = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.read<PlayerStore>();
    final pl = widget.playlist;

    return Scaffold(
      backgroundColor: theme.bg,
      body: PlayerScope(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 12, bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: theme.text),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 5),
                            if (_songs.isNotEmpty)
                              Text(
                                '${_songs.length} 首',
                                style: TextStyle(fontSize: 11, color: theme.textMuted),
                              ),
                          ],
                        ),
                      ),
                      if (_songs.isNotEmpty)
                        GestureDetector(
                          onTap: () => store.play(_songs, 0),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                            decoration: BoxDecoration(
                              color: theme.primary,
                              borderRadius: BorderRadius.circular(50),
                            ),
                            child: const Text('播放全部',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
                          ),
                        ),
                    ],
                  ),
                ),
                if (_loading)
                  const LoadingBlock()
                else if (_songs.isEmpty)
                  EmptyBlock(text: '这个歌单暂时没有可播曲目', detail: KugouAPI.lastPlaylistError)
                else
                  SongList(songs: _songs, onPlay: (i) => store.play(_songs, i)),
                const MiniPlayerSpacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
