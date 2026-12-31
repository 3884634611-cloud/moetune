import 'dart:io' show Platform;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import 'car/car_bridge.dart';
import 'net/kugou_auth.dart';
import 'net/kugou_daily.dart';
import 'net/netease_auth.dart';
import 'net/prefs.dart';
import 'pages/home_page.dart';
import 'player/audio_handler.dart';
import 'player/download_store.dart';
import 'player/playlist_store.dart';
import 'player/player_store.dart';
import 'theme/app_theme.dart';
import 'util/app_update.dart' show kCarBuild;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Prefs.init();
  await _requestNotificationPermission();
  KugouAuth.init();
  KugouDaily.I.init();
  NeteaseAuth.init();
  final handler = await AudioService.init(
    builder: () => MoeTuneAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'cn.moetune.music.channel.audio',
      androidNotificationChannelName: '音乐播放',
      // 通知状态栏小图标用 App 图标轮廓的白色剪影（res/drawable-*/ic_stat_notification.png），
      // 不能用彩色 launcher，否则 SystemUI 会压成灰块。
      androidNotificationIcon: 'drawable/ic_stat_notification',
      // 通知强调色：OriginOS 媒体卡片右下角角标圆底取此色，白剪影音符居中；
      // 与 App 图标青绿(#3B6665)同源，避免沿用旧主题粉(#FF69B4)衬底。
      notificationColor: const Color(0xFF3B6665),
      // 暂停时保留前台服务与通知卡片，避免暂停后媒体卡片直接消失。
      // 注意：保持前台服务时通知本就常驻，不能再开 androidNotificationOngoing（会触发断言）。
      androidStopForegroundOnPause: false,
    ),
  );
  final theme = AppTheme()..load();
  final download = DownloadStore();
  await download.init();
  final playlists = PlaylistStore();
  final store =
      PlayerStore(handler: handler, download: download, playlists: playlists);
  // 车机版：接上方控按键 / 音源抢占 / 返回桌面三个原生通道；手机版不接。
  if (kCarBuild) CarBridge.init(store);
  // 冷启动已是登录态时，启动即拉云端收藏与自建歌单，避免只显示本地缓存。
  if (KugouAuth.loggedIn) {
    // 收藏合并完（可能比歌单列表晚到）后再对齐一次「我喜欢」。
    store.onFavSynced = () {
      if (store.favorites.isNotEmpty) playlists.setLikeSongs(store.favorites);
    };
    store.syncFavoritesFromCloud();
    playlists.syncFromCloud().then((_) {
      if (store.favorites.isNotEmpty) playlists.setLikeSongs(store.favorites);
    });
  }
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: theme),
        ChangeNotifierProvider.value(value: download),
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider.value(value: playlists),
      ],
      child: const MoeTuneApp(),
    ),
  );
}

/// Android 13+ 通知权限需运行时申请，否则锁屏 / 通知栏媒体卡片不显示。
/// 已授予或被永久拒绝则不重复弹窗；iOS 不走此分支。
Future<void> _requestNotificationPermission() async {
  if (!Platform.isAndroid) return;
  final status = await Permission.notification.status;
  if (!status.isGranted && !status.isPermanentlyDenied) {
    await Permission.notification.request();
  }
}

class MoeTuneApp extends StatelessWidget {
  const MoeTuneApp({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<AppTheme>();
    // 状态栏 / 导航栏底色跟随主题背景，图标颜色随浅色 / 深色反转。
    final dark = theme.isDark;
    final overlay = SystemUiOverlayStyle(
      statusBarColor: theme.bg,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: theme.bg,
      systemNavigationBarIconBrightness:
          dark ? Brightness.light : Brightness.dark,
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: MaterialApp(
        title: '元音',
        debugShowCheckedModeBanner: false,
        theme: theme.themeData,
        home: const HomePage(),
        // 点击输入框以外的任意区域自动收起软键盘（登录页 / 首页搜索框等统一生效）。
        builder: (context, child) {
          return GestureDetector(
            onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
            behavior: HitTestBehavior.translucent,
            child: child ?? const SizedBox.shrink(),
          );
        },
      ),
    );
  }
}
