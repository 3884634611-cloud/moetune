import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_source.dart';
import '../models/song.dart';
import '../net/kugou_api.dart';
import '../net/netease_api.dart';
import '../net/netease_auth.dart';
import '../player/download_store.dart';
import '../player/player_store.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/mini_player.dart';
import '../widgets/player_scope.dart';

/// 每日推荐页，对齐安卓 `ui/DailyScreen.kt`。
class DailyPage extends StatefulWidget {
  const DailyPage({super.key});

  @override
  State<DailyPage> createState() => _DailyPageState();
}

class _DailyPageState extends State<DailyPage> {
  List<Song> _songs = [];
  bool _loading = true;
  AppSource _source = AppSource.kugou;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final src = context.read<PlayerStore>().source;
    final isNetease = src == AppSource.netease;
    final list = isNetease
        ? await NeteaseAPI.recommendSongs(cookie: NeteaseAuth.I.cookie)
        : await KugouAPI.dailySongs();
    if (!mounted) return;
    setState(() {
      _source = src;
      _songs = list;
      _error = isNetease
          ? (NeteaseAPI.lastListError.isEmpty ? '网易云每日推荐暂时拿不到' : NeteaseAPI.lastListError)
          : '酷狗每日推荐暂时拿不到，稍后重试';
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.read<PlayerStore>();
    final download = context.watch<DownloadStore>();
    final now = DateTime.now();
    final sourceLabel = _source == AppSource.netease ? '网易云' : '酷狗';
    final today = '${now.month} 月 ${now.day} 日 · $sourceLabel · 每天 6:00 更新';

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
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text('每日推荐',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: theme.text)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Text(today, style: TextStyle(fontSize: 11, color: theme.textFaint)),
                ),
                if (_songs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: () => store.play(_songs, 0),
                          child: Text(
                            '播放全部 ${_songs.length} 首',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.primary),
                          ),
                        ),
                        const SizedBox(width: 18),
                        GestureDetector(
                          onTap: () {
                            final dl = context.read<DownloadStore>();
                            dl.downloadBatch(_songs);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已加入批量下载（${dl.quality.title}）· 可在音乐库查看进度'),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.download_outlined, size: 14, color: theme.primary),
                              const SizedBox(width: 3),
                              Text(
                                '批量下载全部',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.primary),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                if (download.batchRunning)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                    child: Text(
                      '${download.batchText} · ${download.lastMessage ?? ''}',
                      style: TextStyle(fontSize: 10, color: theme.textMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (_loading)
                  const LoadingBlock()
                else if (_songs.isEmpty)
                  EmptyBlock(text: _error.isEmpty ? '每日推荐暂时拿不到，稍后重试' : _error)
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
