/// 应用音源：酷狗 / 网易云 / 自动。
///
/// - [kugou]：搜索与播放都走酷狗（保持旧行为）。
/// - [netease]：搜索与播放都走网易云（需在音乐库登录网易云账号）。
/// - [auto]：搜索走酷狗；无损/Hi-Res 档位优先用网易云匹配补档，
///   网易云给不到目标档位时自动回退酷狗。
enum AppSource {
  kugou('酷狗', '搜索 / 播放都走酷狗'),
  netease('网易云', '搜索 / 播放都走网易云'),
  auto('自动', '酷狗优先 · 缺 24bit 时用网易云补档');

  final String title;
  final String note;
  const AppSource(this.title, this.note);

  static AppSource fromName(String name) => values.firstWhere(
        (e) => e.name == name,
        orElse: () => AppSource.kugou,
      );
}
