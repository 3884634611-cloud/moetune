import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import 'play_mode.dart';

/// 自定义媒体会话 handler：把 just_audio 状态广播给系统锁屏 / 通知栏，
/// 并把系统按键（播放暂停 / 上下首 / 拖动进度）转发回 [PlayerStore]。
///
/// 动态刷新锁屏元数据（歌名 / 歌手 · 当前歌词 / 封面）走 [updateMediaItem]。
class MoeTuneAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer player = AudioPlayer();

  // 系统按键回调，由 PlayerStore 注入；未注入时回退到直接操作 player。
  Future<void> Function()? onPlay;
  Future<void> Function()? onPause;
  Future<void> Function()? onNext;
  Future<void> Function()? onPrev;
  Future<void> Function(Duration position)? onSeek;
  Future<void> Function()? onFavorite;
  Future<void> Function()? onCycleMode;

  /// 当前曲目是否已收藏，决定锁屏爱心实心 / 空心图标。
  bool isFavorite = false;

  /// 当前播放模式，决定媒体面板模式键图标（顺序 / 单曲循环 / 随机）。
  PlayMode playMode = PlayMode.sequence;

  /// 节流 position 回推：避免高频重建通知，约每秒刷新一次会话进度。
  DateTime _lastPosPush = DateTime.fromMillisecondsSinceEpoch(0);

  MoeTuneAudioHandler() {
    player.playbackEventStream.map(_transformEvent).listen(playbackState.add);
    // 兜底：playerStateStream 在暂停 / 恢复 / 缓冲时也会发事件，
    // 若 playbackEventStream 漏发，系统会话仍能拿到最新 playing 状态，
    // 避免锁屏按钮一直卡在「播放中」、点播放仍发暂停。
    player.playerStateStream
        .listen((_) => playbackState.add(_buildState(null)));
    // 部分 ROM 锁屏进度条不会按 speed 自行计时，需周期性回推当前位置，
    // 保证进度条随播放走动；节流到每秒一次，避免频繁重建通知控件。
    player.positionStream.listen((pos) {
      if (!player.playing) return;
      final now = DateTime.now();
      if (now.difference(_lastPosPush) >= const Duration(seconds: 1)) {
        _lastPosPush = now;
        playbackState.add(_buildState(null));
      }
    });
  }

  PlaybackState _transformEvent(PlaybackEvent event) => _buildState(event);

  PlaybackState _buildState(PlaybackEvent? event) {
    final favControl = MediaControl.custom(
      androidIcon: isFavorite
          ? 'drawable/ic_action_favorite'
          : 'drawable/ic_action_favorite_border',
      label: isFavorite ? '取消收藏' : '收藏',
      name: 'favorite',
    );
    final modeControl = MediaControl.custom(
      androidIcon: _modeIcon(playMode),
      label: playMode.label,
      name: 'cycle_mode',
    );
    final controls = [
      modeControl,
      MediaControl.skipToPrevious,
      if (player.playing) MediaControl.pause else MediaControl.play,
      MediaControl.skipToNext,
      favControl,
    ];
    return PlaybackState(
      controls: controls,
      systemActions: const {
        MediaAction.seek,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
      },
      androidCompactActionIndices: const [1, 2, 3],
      // idle 不上报给系统：安卓原生收到 idle 会 stop() 撤掉通知卡片，
      // 初始化 / 切歌间隙 just_audio 短暂 idle 不应导致媒体卡片消失。
      processingState: switch (player.processingState) {
        ProcessingState.idle => AudioProcessingState.ready,
        ProcessingState.loading => AudioProcessingState.loading,
        ProcessingState.buffering => AudioProcessingState.buffering,
        ProcessingState.ready => AudioProcessingState.ready,
        ProcessingState.completed => AudioProcessingState.completed,
      },
      playing: player.playing,
      updatePosition: player.position,
      bufferedPosition: player.bufferedPosition,
      speed: player.speed,
      queueIndex: event?.currentIndex,
    );
  }

  /// 直接把当前曲目元数据推给系统会话。
  /// 注意：父类 `updateMediaItem` 默认是空实现，只有挂 QueueHandler 才会同步队列，
  /// 这里不走它，直接写入 [mediaItem] 流。
  void pushMediaItem(MediaItem item) => mediaItem.add(item);

  @override
  Future<void> play() {
    return onPlay?.call() ?? player.play();
  }

  @override
  Future<void> pause() {
    return onPause?.call() ?? player.pause();
  }

  @override
  Future<void> skipToNext() {
    return onNext?.call() ?? Future.value();
  }

  @override
  Future<void> skipToPrevious() {
    return onPrev?.call() ?? Future.value();
  }

  @override
  Future<void> seek(Duration position) =>
      onSeek?.call(position) ?? player.seek(position);

  /// 锁屏 / 通知栏自定义按键（收藏爱心）回调入口。
  @override
  Future<dynamic> customAction(String name,
      [Map<String, dynamic>? extras]) async {
    if (name == 'favorite') {
      await onFavorite?.call();
      return;
    }
    if (name == 'cycle_mode') {
      await onCycleMode?.call();
      return;
    }
    return super.customAction(name, extras);
  }

  /// 模式态变化后刷新媒体会话，切换模式键图标。
  void setPlayMode(PlayMode mode) {
    if (playMode == mode) return;
    playMode = mode;
    playbackState.add(_buildState(null));
  }

  String _modeIcon(PlayMode mode) => switch (mode) {
        PlayMode.sequence => 'drawable/ic_action_repeat',
        PlayMode.repeatOne => 'drawable/ic_action_repeat_one',
        PlayMode.shuffle => 'drawable/ic_action_shuffle',
      };

  /// 收藏态变化后刷新媒体会话，切换爱心实心 / 空心图标。
  void setFavorite(bool fav) {
    if (isFavorite == fav) return;
    isFavorite = fav;
    playbackState.add(_buildState(null));
  }

  @override
  Future<void> stop() => player.stop();

  /// 系统锁屏 / 线控的切换键（PLAY_PAUSE、HEADSETHOOK）走的是 onClick 这条
  /// deprecated 路径；基类默认实现回调空的 onPlay/onPause，必须在这里自行
  /// 接到标准 play()/pause()，否则暂停后再点播放会静默无反应。
  @override
  // ignore: deprecated_member_use_from_same_package
  Future<void> onClick(MediaButton? button) async {
    final btn = button ?? MediaButton.media;
    switch (btn) {
      case MediaButton.media:
        if (player.playing) {
          await pause();
        } else {
          await play();
        }
        break;
      case MediaButton.next:
        await skipToNext();
        break;
      case MediaButton.previous:
        await skipToPrevious();
        break;
    }
  }
}
