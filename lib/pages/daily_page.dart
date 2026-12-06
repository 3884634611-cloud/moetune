import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/song.dart';
import '../net/kugou_api.dart';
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await KugouAPI.dailySongs();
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
    final now = DateTime.now();
    final today = '${now.month} 月 ${now.day} 日 · 每天 6:00 更新';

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
                    child: GestureDetector(
                      onTap: () => store.play(_songs, 0),
                      child: Text(
                        '播放全部 ${_songs.length} 首',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.primary),
                      ),
                    ),
                  ),
                if (_loading)
                  const LoadingBlock()
                else if (_songs.isEmpty)
                  const EmptyBlock(text: '每日推荐暂时拿不到，可能接口被风控，稍后重试')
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
