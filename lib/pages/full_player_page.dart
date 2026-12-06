import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/song.dart';
import '../net/kugou_share.dart';
import '../player/download_store.dart';
import '../player/playlist_store.dart';
import '../player/player_store.dart';
import '../player/play_mode.dart';
import '../theme/app_theme.dart';
import '../util/screen_awake.dart';
import '../widgets/quality_chip.dart';
import '../widgets/remote_image.dart';

String _formatSec(double sec) {
  final total = sec.round();
  final m = total ~/ 60;
  final s = total % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// 全屏播放页，对齐安卓 `ui/FullPlayerView.kt`：封面页 / 歌词页左右分页。
class FullPlayerPage extends StatefulWidget {
  const FullPlayerPage({super.key, this.onDismiss});

  /// 封面页左滑收起面板回到底部迷你栏的回调。
  final VoidCallback? onDismiss;

  @override
  State<FullPlayerPage> createState() => _FullPlayerPageState();
}

class _FullPlayerPageState extends State<FullPlayerPage>
    with TickerProviderStateMixin {
  final _lyricScroll = ScrollController();
  late final AnimationController _rotateCtrl;
  // 歌词整体淡入用；以及记录上一首歌词所属歌曲，用于判断是否换歌。
  late final AnimationController _lyricFade;
  int _lastLyricSongId = -1;
  // 记录上一次的横竖屏状态：只在切换时改系统栏，避免每次 build 都发一次平台调用。
  bool _lastLandscape = false;
  Size _lastSize = Size.zero;
  late final AnimationController _settleCtrl;
  // 手写跟手翻页：_offset 是整页水平位移（负 = 歌词页从右侧滑入，正 = 右滑收起）
  double _offset = 0;
  double _settleFrom = 0;
  double _settleTo = 0;
  int _page = 0; // 0 封面页 / 1 歌词页
  double? _dragValue; // 进度条拖拽中的临时值
  double? _dragStartX;
  double? _dragStartY;
  double _dragBase = 0;
  bool _dragging = false;
  bool _ignorePointer = false;
  double _lastMoveDx = 0;
  int _gestureStartPage = 0;
  DateTime _lastMoveAt = DateTime.now();
  final _sliderKey = GlobalKey();

  PlayerStore? _storeRef;

  @override
  void initState() {
    super.initState();
    _rotateCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    );
    _lyricFade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      value: 1.0,
    );
    _settleCtrl =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 240),
        )..addListener(() {
          if (!mounted) return;
          final t = Curves.easeOutCubic.transform(_settleCtrl.value);
          setState(() => _offset = _settleFrom + (_settleTo - _settleFrom) * t);
        });
    // 云端「我喜欢」同步失败时给可见提示（此前是静默失败，用户无从察觉）。
    _storeRef = context.read<PlayerStore>();
    _storeRef!.onCloudFav = (ok, note) {
      if (!mounted || ok) return;
      final clean = note.length > 140 ? note.substring(0, 140) : note;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('云端「我喜欢」未同步：$clean'),
          duration: const Duration(seconds: 4),
        ),
      );
    };
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 尺寸一变（旋转）就重算一次；进页面时也会走这里，保证状态栏按当前方向摆放，
    // 不会把上一次会话遗留的沉浸状态带进来。
    final size = MediaQuery.sizeOf(context);
    _applySystemUi(size.width > size.height, size);
  }

  /// 横屏进沉浸式：状态栏和手势条一起收起；配合主题里的 shortEdges，
  /// 窗口才能盖住刘海侧，不再留一条黑边。竖屏或离开本页立刻还原。
  /// 只在方向或屏幕尺寸真正变化时才发平台调用，避免每帧都调。
  void _applySystemUi(bool landscape, Size size) {
    if (landscape == _lastLandscape && size == _lastSize) return;
    _lastLandscape = landscape;
    _lastSize = size;
    _restoreOrEnterImmersive(landscape);
    // 只在这一个页面横屏时保持屏幕常亮，竖屏与其它页面不干预系统息屏。
    ScreenAwake.set(landscape);
  }

  /// 进横屏用 immersiveSticky，回竖屏必须先把两个系统栏显式 show 出来再切回
  /// edgeToEdge：只调 edgeToEdge 在部分机型上不会清掉隐藏标志，状态栏会一直空着。
  static void _restoreOrEnterImmersive(bool landscape) {
    if (landscape) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      return;
    }
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  @override
  void dispose() {
    // 离开播放页时务必取消常亮并还原系统栏，避免整机一直不熄屏或一直全屏。
    _restoreOrEnterImmersive(false);
    ScreenAwake.set(false);
    _storeRef?.onCloudFav = null;
    _lyricScroll.dispose();
    _lyricFade.dispose();
    _settleCtrl.dispose();
    _rotateCtrl.dispose();
    super.dispose();
  }

  void _syncRotate(bool isPlaying) {
    if (isPlaying && !_rotateCtrl.isAnimating) {
      _rotateCtrl.repeat();
    } else if (!isPlaying && _rotateCtrl.isAnimating) {
      _rotateCtrl.stop();
    }
  }

  bool _pointerInSlider(Offset p) {
    final ctx = _sliderKey.currentContext;
    if (ctx == null) return false;
    final box = ctx.findRenderObject();
    if (box is! RenderBox) return false;
    return (box.localToGlobal(Offset.zero) & box.size).contains(p);
  }

  /// 用 Listener 直接读指针，绕开 arena：歌词 ListView / 进度条之外任何位置都能横拖翻页。
  void _onPointerDown(PointerDownEvent e) {
    _dragStartX = e.position.dx;
    _dragStartY = e.position.dy;
    _dragBase = _offset;
    _gestureStartPage = _page;
    _dragging = false;
    _ignorePointer = _pointerInSlider(e.position);
    _lastMoveDx = 0;
    _lastMoveAt = DateTime.now();
  }

  void _onPointerMove(PointerMoveEvent e) {
    final startX = _dragStartX;
    final startY = _dragStartY;
    if (_ignorePointer || startX == null || startY == null) return;
    final dx = e.position.dx - startX;
    final dy = e.position.dy - startY;
    if (!_dragging) {
      // 需要明显横向（约 12 逻辑像素）且比纵向更横，才接管，避免抢歌词滚动与进度条。
      if (dx.abs() < 12 || dx.abs() < dy.abs() * 1.5) return;
      _dragging = true;
      _settleCtrl.stop();
    }
    _lastMoveDx = dx;
    _lastMoveAt = DateTime.now();
    final width = MediaQuery.sizeOf(context).width;
    if (_isLandscape) {
      // 横屏没有封面/歌词翻页，只跟手往右拉，负数不出界，避免内容甩到反面。
      final next = (_dragBase + dx).clamp(0.0, width);
      setState(() => _offset = next);
      return;
    }
    // 从歌词页起手往右划最多回到封面，不越过 0，避免一划到底直接退出。
    final upper = _gestureStartPage == 0 ? width : 0.0;
    final next = (_dragBase + dx).clamp(-width, upper);
    setState(() {
      _offset = next;
      _page = next <= -width / 2 ? 1 : 0;
    });
  }

  void _onPointerUp(PointerEvent e) {
    if (_ignorePointer) {
      _ignorePointer = false;
      _dragStartX = null;
      _dragStartY = null;
      return;
    }
    final started = _dragging;
    _dragging = false;
    _dragStartX = null;
    _dragStartY = null;
    if (!started) return;
    final width = MediaQuery.sizeOf(context).width;
    // 用最近两次移动估算甩动速度，短促快滑也能顺势翻页。
    final elapsed = DateTime.now().difference(_lastMoveAt).inMilliseconds;
    final vx = elapsed <= 40 ? _lastMoveDx / 0.016 : 0.0;
    if (_isLandscape) {
      // 横屏：拉过阈值或右甩就收起播放页，没到就回弹到 0。
      final threshold = (width * 0.18).clamp(80.0, 220.0);
      if (_offset > threshold || vx > 350) {
        _dismissPanel();
      } else {
        _settleAnimate(0);
      }
      return;
    }
    // 封面页从左往右划：跟手拉出，松手过半或右甩即收起播放页。
    if (_offset > 0) {
      if (_offset > width * 0.25 || vx > 350) {
        _dismissPanel();
      } else {
        _settleAnimate(0);
      }
      return;
    }
    final bool toLyric;
    if (vx < -350) {
      toLyric = true;
    } else if (vx > 350) {
      toLyric = false;
    } else {
      toLyric = _offset < -width / 2;
    }
    _settleAnimate(toLyric ? -width : 0);
  }

  void _settleAnimate(double target) {
    _settleFrom = _offset;
    _settleTo = target;
    _page = target <= -MediaQuery.sizeOf(context).width / 2 ? 1 : 0;
    _settleCtrl.forward(from: 0);
  }

  /// 从左往右划到头：收起播放页（面板自身带下滑动画）。
  void _dismissPanel() {
    setState(() {
      _offset = 0;
      _page = 0;
    });
    widget.onDismiss?.call();
  }

  /// 点指示点直接切页，同样走曲线动画。
  void _goPage(int index) {
    final width = MediaQuery.sizeOf(context).width;
    _settleAnimate(index == 1 ? -width : 0);
  }

  bool get _isLandscape =>
      MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;

  /// 按屏幕尺寸自适应缩放：横屏按高度（iPad 放大），竖屏按宽度（安卓宽窄屏适配）。
  double get _uiScale {
    final size = MediaQuery.sizeOf(context);
    if (size.width > size.height) {
      return (size.height / 380).clamp(0.9, 1.7);
    }
    return (size.width / 390).clamp(0.85, 1.1);
  }

  /// 歌词缩放：按屏幕短边分档，横竖屏同档同值（旋转后字号完全一致）。
  /// 用分档而不是连续比例，是为了让 360~1024dp 之间的各种屏幕都落到一个
  /// 明确的字号档位，不会算出"既不像手机也不像平板"的中间值。
  double get _lyricScale {
    final size = MediaQuery.sizeOf(context);
    final shortSide = size.width < size.height ? size.width : size.height;
    if (shortSide < 380) return 1.00; // 小屏手机（SE / 迷你机型）
    if (shortSide < 430) return 1.08; // 主流手机
    if (shortSide < 520) return 1.20; // 大屏手机 / 小折叠外屏
    if (shortSide < 640) return 1.45; // 折叠展开 / 小平板
    if (shortSide < 760) return 1.85; // iPad mini 一档
    return 2.15; // 10 寸以上平板
  }

  double get _lyricLineHeight => 48.0 * _lyricScale;

  // 外层固定留白：不随滚动，保证上下边缘始终有空隙
  double get _lyricOuterPad =>
      MediaQuery.sizeOf(context).height > 500 ? 16.0 : 10.0;
  // 内层缓冲：首尾行可滚动到边缘居中
  double get _lyricInnerPad => 8.0;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    final store = context.watch<PlayerStore>();
    final download = context.watch<DownloadStore>();
    final song = store.current;
    _syncRotate(store.isPlaying);

    if (store.activeLyricIndex >= 0 && _lyricScroll.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_lyricScroll.hasClients) return;
        final lineCenter =
            _lyricInnerPad +
            store.activeLyricIndex * _lyricLineHeight +
            _lyricLineHeight / 2;
        final offset = lineCenter - _lyricScroll.position.viewportDimension / 2;
        _lyricScroll.jumpTo(
          offset.clamp(0.0, _lyricScroll.position.maxScrollExtent),
        );
      });
    }

    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height;
    _applySystemUi(landscape, size);

    return SafeArea(
      top: true,
      bottom: !landscape,
      left: true,
      right: true,
      child: landscape
          // 横屏不分页（封面与歌词已左右并排常驻），整页往右划只做一件事：收起播放页。
          // 走的是同一套指针层，位移直接映射到 _offset，松手过半或右甩即收起。
          ? Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _onPointerDown,
              onPointerMove: _onPointerMove,
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerUp,
              child: Transform.translate(
                offset: Offset(_offset, 0),
                child: _landscapeLayout(theme, store, download, song),
              ),
            )
          // 指针层包住整页：顶栏、控件、左边缘都能起手；但只有中间内容区跟随位移。
          : Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _onPointerDown,
              onPointerMove: _onPointerMove,
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerUp,
              child: Column(
                children: [
                  _topBar(theme),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      clipBehavior: Clip.hardEdge,
                      children: [
                        Transform.translate(
                          offset: Offset(_offset, 0),
                          child: _coverPage(theme, store, song),
                        ),
                        // 歌词页跟在右侧同步滑动，到位后与封面页互换。
                        Transform.translate(
                          offset: Offset(_offset + size.width, 0),
                          child: _lyricPage(theme, store),
                        ),
                      ],
                    ),
                  ),
                  _middleRow(theme, store, download, song),
                  _progressSection(theme, store),
                  _controls(theme, store, download, song),
                ],
              ),
            ),
    );
  }

  /// 横屏左右分栏：左侧封面 / 信息 / 控制，右侧歌词常驻。
  Widget _landscapeLayout(
    AppTheme theme,
    PlayerStore store,
    DownloadStore download,
    Song? song,
  ) {
    final s = _uiScale;
    return Row(
      children: [
        Expanded(
          flex: 5,
          child: Padding(
            padding: EdgeInsets.only(left: _isLandscape ? 28 : 0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _coverArt(theme, song, 84 * s),
                SizedBox(height: 6 * s),
                _metaText(theme, store, song),
                SizedBox(height: 2 * s),
                _middleRow(theme, store, download, song),
                _progressSection(theme, store),
                const SizedBox(height: 0),
                _controls(theme, store, download, song),
              ],
            ),
          ),
        ),
        Expanded(flex: 6, child: _lyricPage(theme, store)),
      ],
    );
  }

  Widget _topBar(AppTheme theme) {
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          const SizedBox(width: 48),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '正在播放',
                  style: TextStyle(fontSize: 13, color: theme.textMuted),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [0, 1].map((page) {
                    final active = _page == page;
                    return GestureDetector(
                      onTap: () => _goPage(page),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: active ? 18 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: active ? theme.primary : theme.border,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _coverArt(AppTheme theme, Song? song, double size) {
    final coverKey = ValueKey('${song?.id ?? 0}-${song?.kugouHash ?? ''}');
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween(begin: 0.92, end: 1.0).animate(anim),
          child: child,
        ),
      ),
      child: Container(
        key: coverKey,
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: theme.isDark ? theme.card : Colors.white,
          boxShadow: [
            BoxShadow(color: theme.shadow, blurRadius: 16, spreadRadius: 2),
          ],
        ),
        padding: const EdgeInsets.all(10),
        child: RotationTransition(
          turns: _rotateCtrl,
          child: ClipOval(
            child: RemoteImage(url: song?.picURL ?? '', placeholderSize: 36),
          ),
        ),
      ),
    );
  }

  Widget _metaText(AppTheme theme, PlayerStore store, Song? song) {
    final coverKey = ValueKey('${song?.id ?? 0}-${song?.kugouHash ?? ''}');
    final s = _uiScale;
    final titleSize = _isLandscape ? 18.0 * s : 20.0 * s;
    final artistSize = _isLandscape ? 13.0 * s : 15.0 * s;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: Column(
        key: coverKey,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              song?.name ?? '元音',
              style: TextStyle(
                fontSize: titleSize,
                fontWeight: FontWeight.bold,
                color: theme.text,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
          ),
          SizedBox(height: _isLandscape ? 5 * s : 10 * s),
          Text(
            store.errorText ?? song?.artist ?? '',
            style: TextStyle(
              fontSize: artistSize,
              color: store.errorText != null
                  ? theme.primary
                  : theme.text.withValues(alpha: 0.7),
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _coverPage(AppTheme theme, PlayerStore store, Song? song) {
    final s = _uiScale;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _coverArt(theme, song, 240 * s),
          SizedBox(height: 30 * s),
          _metaText(theme, store, song),
        ],
      ),
    );
  }

  Widget _lyricPage(AppTheme theme, PlayerStore store) {
    final ls = _lyricScale;
    // 换歌（整套歌词被替换）时整体淡入，避免新旧歌词硬切。
    final lyricSongId = store.current?.id ?? -1;
    if (lyricSongId != _lastLyricSongId) {
      _lastLyricSongId = lyricSongId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _lyricFade.forward(from: 0);
      });
    }
    if (store.lyric.isEmpty) {
      return Center(
        child: Text(
          '暂无歌词',
          style: TextStyle(fontSize: 12 * ls, color: theme.textFaint),
        ),
      );
    }
    return FadeTransition(
      opacity: _lyricFade,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: _lyricOuterPad),
        child: ListView.builder(
          controller: _lyricScroll,
          itemCount: store.lyric.length,
          padding: EdgeInsets.only(top: _lyricInnerPad, bottom: _lyricInnerPad),
          itemBuilder: (_, i) {
            final LyricLine line = store.lyric[i];
            final active = i == store.activeLyricIndex;
            return SizedBox(
              height: _lyricLineHeight,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 18 * ls),
                  // 字号 / 字重 / 颜色随当前句平滑过渡 => 歌词渐入渐出。
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOut,
                    style: TextStyle(
                      fontSize: active ? 17 * ls : 14 * ls,
                      fontWeight: active ? FontWeight.bold : FontWeight.normal,
                      color: active
                          ? theme.primary
                          : theme.textMuted.withValues(alpha: 0.55),
                      height: 1.25,
                    ),
                    // 长句超出栏宽时整体等比缩小，绝不截字。
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        line.text,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _progressSection(AppTheme theme, PlayerStore store) {
    final duration = store.duration > 0 ? store.duration : 1.0;
    final s = _uiScale;
    final timeSize = 11.0 * s;
    // 包一层 key：横向手势要避开进度条区域，否则拖进度会被当成翻页。
    return Container(
      key: _sliderKey,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _formatSec(store.progress),
                    style: TextStyle(
                      fontSize: timeSize,
                      color: theme.textFaint,
                    ),
                  ),
                ),
                const QualityChip(),
                Expanded(
                  child: Text(
                    _formatSec(store.duration),
                    style: TextStyle(
                      fontSize: timeSize,
                      color: theme.textFaint,
                    ),
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: _isLandscape ? 0 : 4),
            child: Slider(
              value: (_dragValue ?? store.progress)
                  .clamp(0.0, duration)
                  .toDouble(),
              max: duration,
              onChanged: (v) => setState(() => _dragValue = v),
              onChangeEnd: (v) {
                store.seekTo(v);
                setState(() => _dragValue = null);
              },
              activeColor: theme.primary,
              inactiveColor: theme.secondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _middleRow(
    AppTheme theme,
    PlayerStore store,
    DownloadStore download,
    Song? song,
  ) {
    final isFav = song != null && store.isFavorite(song);
    final compact = _isLandscape;
    final s = _uiScale;
    final btnConstraints = compact
        ? BoxConstraints(minWidth: 36 * s, minHeight: 36 * s, maxHeight: 36 * s)
        : const BoxConstraints();
    final iconSize = compact ? 22.0 * s : 24.0 * s;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 0 : 10 * s),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          IconButton(
            onPressed: () {
              if (song != null) store.toggleFavorite(song);
            },
            padding: EdgeInsets.zero,
            constraints: btnConstraints,
            icon: Icon(
              isFav ? Icons.favorite : Icons.favorite_border,
              color: isFav ? theme.primary : theme.textMuted,
              size: iconSize,
            ),
          ),
          IconButton(
            onPressed: () => _openAddToPlaylist(song),
            padding: EdgeInsets.zero,
            constraints: btnConstraints,
            icon: Icon(
              Icons.playlist_add,
              color: theme.textMuted,
              size: iconSize,
            ),
          ),
          IconButton(
            onPressed: () => _share(song),
            padding: EdgeInsets.zero,
            constraints: btnConstraints,
            icon: Icon(Icons.share, color: theme.textMuted, size: iconSize),
          ),
        ],
      ),
    );
  }

  // MARK: - 添加到本地歌单

  void _openAddToPlaylist(Song? song) {
    if (song == null) return;
    final theme = context.read<AppTheme>();
    final plStore = context.read<PlaylistStore>();

    showModalBottomSheet(
      context: context,
      backgroundColor: theme.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (sheetCtx, setSheet) {
            return SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Text(
                      '添加到歌单',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: theme.text,
                      ),
                    ),
                  ),
                  for (final pl in plStore.playlists)
                    ListTile(
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: RemoteImage(
                            url: pl.cover,
                            placeholderSize: 16,
                          ),
                        ),
                      ),
                      title: Text(
                        pl.name,
                        style: TextStyle(fontSize: 14, color: theme.text),
                      ),
                      subtitle: Text(
                        '${pl.songs.length} 首',
                        style: TextStyle(fontSize: 11, color: theme.textMuted),
                      ),
                      trailing: Icon(
                        plStore.contains(pl.id, song)
                            ? Icons.check_circle
                            : Icons.add_circle_outline,
                        color: plStore.contains(pl.id, song)
                            ? theme.primary
                            : theme.textMuted,
                      ),
                      onTap: () {
                        plStore.toggleSong(pl.id, song);
                        setSheet(() {});
                      },
                    ),
                  ListTile(
                    leading: Icon(Icons.add, color: theme.textMuted),
                    title: Text(
                      '新建歌单',
                      style: TextStyle(fontSize: 14, color: theme.primary),
                    ),
                    onTap: () => _createPlaylist(song, setSheet),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _createPlaylist(Song song, StateSetter setSheet) async {
    final theme = context.read<AppTheme>();
    final plStore = context.read<PlaylistStore>();
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: theme.card,
        title: const Text('新建歌单'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '歌单名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(ctrl.text),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) return;
    final id = plStore.create(name);
    plStore.addSong(id, song);
    setSheet(() {});
  }

  // MARK: - 系统分享

  Future<void> _share(Song? song) async {
    if (song == null) return;
    final url = await KugouShare.shareUrl(song);
    if (url.isEmpty) return;
    await Share.share(url);
  }

  Widget _controls(
    AppTheme theme,
    PlayerStore store,
    DownloadStore download,
    Song? song,
  ) {
    final mode = store.playMode;
    final s = _uiScale;
    final IconData modeIcon;
    final Color modeTint;
    switch (mode) {
      case PlayMode.sequence:
        modeIcon = Icons.repeat;
        modeTint = theme.textMuted;
      case PlayMode.repeatOne:
        modeIcon = Icons.repeat_one;
        modeTint = theme.primary;
      case PlayMode.shuffle:
        modeIcon = Icons.shuffle;
        modeTint = theme.primary;
    }

    return Padding(
      padding: _isLandscape
          ? EdgeInsets.fromLTRB(24, 0, 24, 4 * s)
          : EdgeInsets.fromLTRB(24, 8 * s, 24, 16 * s),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            onPressed: store.cyclePlayMode,
            icon: Icon(modeIcon, color: modeTint, size: 28 * s),
            tooltip: mode.label,
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: store.prev,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                icon: Icon(
                  Icons.skip_previous,
                  color: theme.text,
                  size: _isLandscape ? 26 * s : 30 * s,
                ),
              ),
              SizedBox(width: _isLandscape ? 10 * s : 20 * s),
              Container(
                width: _isLandscape ? 42 * s : 58 * s,
                height: _isLandscape ? 42 * s : 58 * s,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.primary,
                  boxShadow: [
                    BoxShadow(
                      color: theme.shadow,
                      blurRadius: 10,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: IconButton(
                  onPressed: store.toggle,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: Icon(
                    store.isPlaying ? Icons.pause : Icons.play_arrow,
                    color: Colors.white,
                    size: _isLandscape ? 22 * s : 28 * s,
                  ),
                ),
              ),
              SizedBox(width: _isLandscape ? 10 * s : 20 * s),
              IconButton(
                onPressed: store.next,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                icon: Icon(
                  Icons.skip_next,
                  color: theme.text,
                  size: _isLandscape ? 26 * s : 30 * s,
                ),
              ),
            ],
          ),
          _downloadButton(theme, download, song),
        ],
      ),
    );
  }

  Widget _downloadButton(AppTheme theme, DownloadStore download, Song? song) {
    if (song == null) return const SizedBox(width: 48);
    if (download.isDownloaded(song)) {
      return IconButton(
        onPressed: null,
        icon: Icon(Icons.check_circle, color: theme.primary, size: 22),
      );
    }
    if (download.isDownloading(song)) {
      final pct = download.progress[song.id] ?? 0.0;
      return SizedBox(
        width: 32,
        height: 32,
        child: CircularProgressIndicator(
          value: pct,
          color: theme.primary,
          strokeWidth: 2,
        ),
      );
    }
    return IconButton(
      onPressed: () => download.download(song),
      icon: Icon(Icons.download, color: theme.textMuted, size: 24),
    );
  }
}
