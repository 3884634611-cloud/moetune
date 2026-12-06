import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/song.dart';
import '../net/kugou_api.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/remote_image.dart';

/// 推荐歌单页：两列封面网格，对齐安卓 `ui/RecommendScreen.kt`。
class RecommendPage extends StatefulWidget {
  final void Function(Playlist playlist) onOpen;
  const RecommendPage({super.key, required this.onOpen});

  @override
  State<RecommendPage> createState() => _RecommendPageState();
}

class _RecommendPageState extends State<RecommendPage> {
  List<Playlist> _playlists = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list = await KugouAPI.playlists();
    if (!mounted) return;
    setState(() {
      _playlists = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();

    late final Widget body;
    if (_loading) {
      body = const LoadingBlock();
    } else if (_playlists.isEmpty) {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          EmptyBlock(text: '推荐歌单暂时拿不到', detail: KugouAPI.lastPlaylistError),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: _load,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              decoration: BoxDecoration(
                color: theme.primary,
                borderRadius: BorderRadius.circular(50),
              ),
              child: const Text('重新加载',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
            ),
          ),
        ],
      );
    } else {
      final rows = <List<Playlist>>[];
      for (var i = 0; i < _playlists.length; i += 2) {
        rows.add(_playlists.sublist(i, i + 2 > _playlists.length ? _playlists.length : i + 2));
      }

      body = SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          children: [
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var j = 0; j < row.length; j++) ...[
                      if (j > 0) const SizedBox(width: 12),
                        Expanded(
                          child: _PlaylistCard(playlist: row[j], onTap: () => widget.onOpen(row[j])),
                        ),
                    ],
                    if (row.length == 1) const Spacer(),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    return Scaffold(backgroundColor: theme.bg, body: SafeArea(child: body));
  }
}

class _PlaylistCard extends StatelessWidget {
  final Playlist playlist;
  final VoidCallback onTap;
  const _PlaylistCard({required this.playlist, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: RemoteImage(url: playlist.cover, placeholderSize: 22),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            playlist.name,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              height: 1.25,
              color: theme.text,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 3),
          Text('${playlist.count} 收藏',
              style: TextStyle(fontSize: 10, color: theme.textFaint)),
        ],
      ),
    );
  }
}
