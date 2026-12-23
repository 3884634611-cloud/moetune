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
import '../widgets/mini_player.dart';

const List<(int, String)> _topListsKugou = [
  (8888, 'TOP500'),
  (6666, '飙升榜'),
  (74534, '新歌榜'),
  (31308, '内地榜'),
];

const List<(int, String)> _topListsNetease = [
  (3778678, '热歌榜'),
  (3779629, '新歌榜'),
  (19723756, '飙升榜'),
  (2884035, '原创榜'),
];

/// 发现页：双入口 + 榜单切换 + 榜单曲目，对齐安卓 `ui/DiscoverScreen.kt`。
class DiscoverPage extends StatefulWidget {
  final VoidCallback onDaily;
  final VoidCallback onRecommend;
  const DiscoverPage({super.key, required this.onDaily, required this.onRecommend});

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  int _activeTop = 0;
  List<Song> _songs = [];
  bool _loading = true;
  AppSource _source = AppSource.kugou;

  List<(int, String)> get _topLists =>
      _source == AppSource.netease ? _topListsNetease : _topListsKugou;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final id = _topLists[_activeTop].$1;
    final src = context.read<PlayerStore>().source;
    final list = src == AppSource.netease
        ? await NeteaseAPI.playlistSongs(id, limit: 100, cookie: NeteaseAuth.I.cookie)
        : await KugouAPI.rankSongs(id);
    if (!mounted) return;
    setState(() {
      _songs = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.watch<PlayerStore>();
    final currentSource = context.watch<PlayerStore>().source;
    if (currentSource != _source) {
      _source = currentSource;
      if (_source == AppSource.netease && _activeTop >= _topListsNetease.length) {
        _activeTop = 0;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Row(
              children: [
                HomeEntryCard(
                  title: '每日推荐',
                  subtitle: '每天 30 首',
                  icon: Icons.calendar_today,
                  tint: theme.primary,
                  bg: theme.primary.withValues(alpha: 0.14),
                  onClick: widget.onDaily,
                ),
                const SizedBox(width: 12),
                HomeEntryCard(
                  title: '猜你喜欢',
                  subtitle: '推荐歌单',
                  icon: Icons.explore,
                  tint: theme.isDark
                      ? const Color(0xFFA79BE8)
                      : const Color(0xFF8E7CC3),
                  bg: theme.isDark
                      ? const Color(0xFF2A2340)
                      : const Color(0xFFEFEAF7),
                  onClick: widget.onRecommend,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < _topLists.length; i++)
                    Padding(
                      padding: EdgeInsets.only(right: i == _topLists.length - 1 ? 0 : 8),
                      child: _TopTab(
                        label: _topLists[i].$2,
                        selected: i == _activeTop,
                        onTap: () {
                          if (_activeTop != i) {
                            _activeTop = i;
                            _load();
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_songs.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Text(
                    _topLists[_activeTop].$2,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: theme.text),
                  ),
                  const Spacer(),
                  Text('${_songs.length} 首', style: TextStyle(fontSize: 12, color: theme.textFaint)),
                ],
              ),
            ),
          if (_loading)
            const LoadingBlock()
          else if (_songs.isEmpty)
            const EmptyBlock(text: '榜单暂时拿不到，稍后重试')
          else
            SongList(songs: _songs, onPlay: (i) => store.play(_songs, i)),
          const MiniPlayerSpacer(),
        ],
      ),
    );
  }
}

class _TopTab extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _TopTab({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? theme.primary : theme.card,
          borderRadius: BorderRadius.circular(50),
          border: Border.all(
            color: selected ? Colors.transparent : theme.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : theme.textMuted,
          ),
        ),
      ),
    );
  }
}
