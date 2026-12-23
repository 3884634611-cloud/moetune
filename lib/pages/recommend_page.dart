import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_source.dart';
import '../models/song.dart';
import '../net/kugou_api.dart';
import '../net/netease_api.dart';
import '../net/netease_auth.dart';
import '../player/player_store.dart';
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
  AppSource _source = AppSource.kugou;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final src = context.read<PlayerStore>().source;
    final isNetease = src == AppSource.netease;
    final list = isNetease
        ? await NeteaseAPI.personalizedPlaylists(cookie: NeteaseAuth.I.cookie)
        : await KugouAPI.playlists();
    if (!mounted) return;
    setState(() {
      _source = src;
      _playlists = list;
      _error = isNetease
          ? (NeteaseAPI.lastListError.isEmpty ? '网易云推荐歌单暂时拿不到' : NeteaseAPI.lastListError)
          : (KugouAPI.lastPlaylistError.isEmpty ? '酷狗推荐歌单暂时拿不到' : KugouAPI.lastPlaylistError);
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
          EmptyBlock(text: _error.isEmpty ? '推荐歌单暂时拿不到' : _error),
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
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
              child: Text(
                '${_source == AppSource.netease ? '网易云' : '酷狗'} · 推荐歌单',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.textMuted),
              ),
            ),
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
          Text(_countText(playlist),
              style: TextStyle(fontSize: 10, color: theme.textFaint)),
        ],
      ),
    );
  }
}

String _countText(Playlist playlist) {
  if (playlist.sourceName != 'netease') return '${playlist.count} 收藏';
  final n = playlist.count;
  if (n >= 100000000) return '${(n / 100000000).toStringAsFixed(1)} 亿播放';
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)} 万播放';
  return '$n 播放';
}
