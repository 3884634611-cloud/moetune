import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_source.dart';
import '../models/song.dart';
import '../net/kugou_api.dart';
import '../net/kugou_auth.dart';
import '../net/kugou_daily.dart';
import '../net/netease_api.dart';
import '../net/netease_auth.dart';
import '../player/player_store.dart';
import '../player/playlist_store.dart';
import '../theme/app_theme.dart';
import '../util/app_update.dart';
import '../util/background_keepalive.dart';
import '../widgets/common.dart';
import '../widgets/mini_player.dart';
import '../widgets/player_scope.dart';
import 'daily_page.dart';
import 'discover_page.dart';
import 'library_page.dart';
import 'login_page.dart';
import 'playlist_detail_page.dart';
import 'recommend_page.dart';

enum _Tab { home, discover, library }

/// 主页：顶栏 + 搜索 + 三 Tab 分页，对齐安卓 `ui/HomeScreen.kt`。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _controller = TextEditingController();
  final _pageCtrl = PageController();
  _Tab _tab = _Tab.home;

  List<Song> _results = [];
  bool _loading = false;
  String? _searchError;

  Future<void> _search(String keyword) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return;
    FocusScope.of(context).unfocus();
    final src = context.read<PlayerStore>().source;
    setState(() {
      _loading = true;
      _searchError = null;
    });
    try {
      final list = src == AppSource.netease
          ? await NeteaseAPI.search(kw, cookie: NeteaseAuth.I.cookie)
          : await KugouAPI.search(kw);
      if (mounted) setState(() => _results = list);
    } catch (e) {
      if (mounted) setState(() => _searchError = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _clearSearch() {
    _controller.clear();
    setState(() {
      _results = [];
      _searchError = null;
    });
  }

  void _openDaily() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DailyPage()));
  }

  void _openRecommend() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RecommendPage(
          onOpen: (pl) => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => PlaylistDetailPage(playlist: pl)),
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    KugouAuth.addListener(_onAuthChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncIfLoggedIn());
    // 后台保活引导：未加入电池白名单 / 通知权限被永久拒绝时给出设置入口。
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (!mounted) return;
      await BackgroundKeepAlive.guideOnStart(context);
    });
    // 冷启动后延迟 1.5s 检查更新（不阻塞首屏、不抢播放链路）。
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (!mounted) return;
      await autoCheckUpdate(context);
    });
  }

  void _onAuthChanged() {
    if (!mounted) return;
    _syncIfLoggedIn();
  }

  void _syncIfLoggedIn() {
    final ps = context.read<PlayerStore>();
    final pl = context.read<PlaylistStore>();
    if (KugouAuth.loggedIn) {
      ps.syncFavoritesFromCloud();
      pl.syncFromCloud();
    } else {
      ps.resetCloudSync();
      pl.resetCloudSync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      KugouDaily.I.maybeAutoRun();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    KugouAuth.removeListener(_onAuthChanged);
    _controller.dispose();
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.watch<PlayerStore>();

    return PlayerScope(
      child: Scaffold(
        backgroundColor: theme.bg,
        body: Column(
          children: [
            SafeArea(
              bottom: false,
              child: Column(
                children: [
                  _topBar(theme),
                  _searchBar(theme),
                  _tabBar(theme),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pageCtrl,
                onPageChanged: (i) => setState(() => _tab = _Tab.values[i]),
                children: [
                  _homeBody(theme, store),
                  DiscoverPage(onDaily: _openDaily, onRecommend: _openRecommend),
                  const LibraryPage(),
                ],
              ),
            ),
            const MiniPlayerSpacer(height: 60),
          ],
        ),
      ),
    );
  }

  Widget _topBar(AppTheme theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => showThemeColorMenu(context),
            // 长按标题 = 手动检查更新（有新版直接弹更新卡片）
            onLongPress: () => manualCheckUpdate(context),
            child: Text('元音',
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.bold, color: theme.primary)),
          ),
          const Spacer(),
          const SizedBox(width: 12),
          AccountAvatar(
            onClick: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const LoginPage()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchBar(AppTheme theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Container(
        decoration: BoxDecoration(
          color: theme.searchBg,
          borderRadius: BorderRadius.circular(50),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Row(
          children: [
            Icon(Icons.search, size: 18, color: theme.textFaint),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _controller,
                maxLines: 1,
                textInputAction: TextInputAction.search,
                cursorColor: theme.primary,
                onSubmitted: _search,
                style: TextStyle(color: theme.text, fontSize: 13),
                decoration: InputDecoration(
                  hintText: '搜索音乐、歌手、歌单',
                  hintStyle: TextStyle(color: theme.textFaint, fontSize: 13),
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
            if (_controller.text.isNotEmpty || _results.isNotEmpty)
              GestureDetector(
                onTap: _clearSearch,
                child: Icon(Icons.close, size: 16, color: theme.textFaint),
              ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => _search(_controller.text),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: theme.primary,
                  borderRadius: BorderRadius.circular(50),
                ),
                child: const Text('搜索',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabBar(AppTheme theme) {
    const labels = ['首页', '发现', '音乐库'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: GestureDetector(
                onTap: () => _pageCtrl.animateToPage(i,
                    duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: _Tab.values[i] == _tab ? theme.hover : Colors.transparent,
                    borderRadius: BorderRadius.circular(50),
                  ),
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: _Tab.values[i] == _tab ? FontWeight.w600 : FontWeight.w500,
                      color: _Tab.values[i] == _tab ? theme.primary : theme.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          const Spacer(),
          Row(
            children: [
              for (var i = 0; i < labels.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _Tab.values[i] == _tab ? theme.primary : theme.border,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _homeBody(AppTheme theme, PlayerStore store) {
    if (_loading) return const LoadingBlock();
    if (_searchError != null) {
      return EmptyBlock(text: '搜索失败', detail: _searchError!);
    }
    if (_results.isNotEmpty) {
      return SingleChildScrollView(
        child: SongList(songs: _results, onPlay: (i) => store.play(_results, i)),
      );
    }

    return SingleChildScrollView(
      child: Column(
        children: [
          // Hero 文案
          Column(
            children: [
              Text('♪', style: TextStyle(fontSize: 28, color: theme.primary)),
              const SizedBox(height: 3),
              Text('元音',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: theme.text)),
              // 原副标题行已隐藏，保留该行行距占位
              const SizedBox(height: 2),
              const SizedBox(height: 14),
            ],
          ),
          const SizedBox(height: 4),
          // 歌手快捷标签
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tag in ['周杰伦', '林俊杰', '陈奕迅', '毛不易'])
                  GestureDetector(
                    onTap: () {
                      _controller.text = tag;
                      _search(tag);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(50),
                        border: Border.all(color: theme.border),
                      ),
                      child: Text(tag, style: TextStyle(fontSize: 11.5, color: theme.primary)),
                    ),
                  ),
              ],
            ),
          ),
          // 双入口卡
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
                  onClick: _openDaily,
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
                  onClick: _openRecommend,
                ),
              ],
            ),
          ),
          // 最近播放
          if (store.recent.isNotEmpty) ...[
            const SectionTitle(text: '最近播放'),
            SongList(
              songs: store.recent,
              onPlay: (i) => store.play(store.recent, i),
            ),
          ],
        ],
      ),
    );
  }
}
