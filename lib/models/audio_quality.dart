/// 四档音质，对齐安卓 `model/AudioQuality.kt`：Hi-Res / FLAC / 高品质 / 标准。
enum AudioQuality {
  standard(128),
  high(320),
  flac(999),
  hires(1001);

  final int rawValue;
  const AudioQuality(this.rawValue);

  String get title => switch (this) {
        AudioQuality.standard => '标准',
        AudioQuality.high => '高品质',
        AudioQuality.flac => 'FLAC',
        AudioQuality.hires => 'Hi-Res',
      };

  String get detail => switch (this) {
        AudioQuality.standard => '128k',
        AudioQuality.high => '320k',
        AudioQuality.flac => 'SQ',
        AudioQuality.hires => '24bit',
      };

  String get format => switch (this) {
        AudioQuality.standard || AudioQuality.high => 'MP3',
        AudioQuality.flac || AudioQuality.hires => 'FLAC',
      };

  int get br => switch (this) {
        AudioQuality.standard => 128,
        AudioQuality.high => 320,
        AudioQuality.flac || AudioQuality.hires => 999,
      };

  /// 酷狗 /v5/url 的 quality 值。
  String get kugouQuality => switch (this) {
        AudioQuality.standard => '128',
        AudioQuality.high => '320',
        AudioQuality.flac => 'flac',
        AudioQuality.hires => 'high',
      };

  bool get wantsLossless => this == AudioQuality.flac || this == AudioQuality.hires;

  /// 网易云 `/api/song/enhance/player/url/v1` 的 level 值。
  /// Hi-Res 档直接请求 jymaster（超清母带）：服务端会按账号权益自动降到最高可用档，
  /// 实际返回的档位以回包 `level` 字段为准。
  String get neteaseLevel => switch (this) {
        AudioQuality.standard => 'standard',
        AudioQuality.high => 'exhigh',
        AudioQuality.flac => 'lossless',
        AudioQuality.hires => 'jymaster',
      };

  String get neteaseEncodeType => wantsLossless ? 'flac' : 'mp3';

  String get note => switch (this) {
        AudioQuality.standard => '128kbps MP3，省流量',
        AudioQuality.high => '320kbps MP3，接近 CD 细节',
        AudioQuality.flac => 'FLAC 无损，酷狗实测约 948kbps',
        AudioQuality.hires => 'Hi-Res 高解析 · 24bit FLAC',
      };

  static AudioQuality fromRaw(int raw) =>
      values.firstWhere((e) => e.rawValue == raw, orElse: () => AudioQuality.flac);
}

/// 取址回调：url 为空表示无可用地址。
typedef SongUrlCB = void Function(String? url, int br, String type);
