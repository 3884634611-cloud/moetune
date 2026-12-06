/// 播放模式，对齐安卓 `player/PlayerManager.kt` 的 `PlayMode`。
enum PlayMode {
  sequence('顺序播放'),
  repeatOne('单曲循环'),
  shuffle('随机播放');

  final String label;
  const PlayMode(this.label);

  /// 顺序 → 单曲循环 → 随机 → 顺序 循环切换。
  PlayMode next() => switch (this) {
        PlayMode.sequence => PlayMode.repeatOne,
        PlayMode.repeatOne => PlayMode.shuffle,
        PlayMode.shuffle => PlayMode.sequence,
      };
}
