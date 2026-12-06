# MoeTune Flutter 重写蓝本

目标：**一套 Flutter 源码同时出 Android 与 iOS**，功能对齐安卓原生 `android/`（v245）。
现有 `android/`（Kotlin/Compose）、`ios-swiftui/`（Swift）不再继续推进，仅作口径对照。

## 1. 双端标识

| 端 | applicationId / bundleId | 备注 |
| --- | --- | --- |
| Android | `cn.moetune.music` | 对齐现安卓包名 |
| iOS | `cn.moetune.native` | 对齐 iOS 拟用包名 |

`flutter create` 补齐双端壳后，在 `android/app/build.gradle.kts` 与 Xcode `Signing` 里分别设置。

## 2. 模块映射（Kotlin → Dart）

| 安卓 Kotlin | Flutter Dart | 职责 |
| --- | --- | --- |
| `model/Song.kt` / `SongJson.kt` | `lib/models/song.dart` | Song / Playlist / LyricLine 模型 + fromJson/toJson |
| `net/Http.kt` | `lib/net/http_client.dart` | dio 单例、超时基线、主线程回调 |
| `net/KugouCrypto.kt` | `lib/net/kugou_crypto.dart` | md5 / aesCbc / rsaNoPadding / oaep / hex / base64 |
| `net/KugouSigned.kt` | `lib/net/kugou_signed.dart` | 种子、salt、签名、request 构造、登录态贯通 |
| `net/KugouAPI.kt` | `lib/net/kugou_api.dart` | search / playInfo / lyric / rankSongs / dailySongs / playlists / playlistTracks |
| `net/KugouAuth.kt` | `lib/net/kugou_auth.dart` | 验证码 / 密码 / 微信 / token 兑换 / 风控流程 |
| `net/KugouFavorites.kt` | `lib/net/kugou_favorites.dart` | 云收藏双向同步 / 历史上报 |
| `net/RiskFingerprint.kt` | `lib/net/risk_fingerprint.dart` | sid/edt 行为指纹 |
| `net/LyricParser.kt` | `lib/net/lyric_parser.dart` | LRC 解析 + 毫秒归一 + 去重 |
| `net/Prefs.kt` | `lib/net/prefs.dart` | shared_preferences 封装 |
| `player/PlayerManager.kt` | `lib/player/audio_player.dart` + `lib/player/audio_handler.dart` | 队列 / 状态 / 切歌 / 进度 / 歌词高亮 |
| `player/MusicService.kt` / `QueueForwardingPlayer.kt` / `LyricMediaNotificationProvider.kt` | `lib/player/audio_handler.dart`（audio_service 接管） | 后台服务 / 媒体会话 / 锁屏歌词副标题 |
| `download/DownloadManager.kt` | `lib/download/download_manager.dart` | 本地下载 |
| `ui/Theme.kt` | `lib/theme/app_theme.dart` | 粉 / 淡蓝 / 天青三色 + 中性文字色 |
| `ui/HomeScreen.kt` 等各屏 | `lib/pages/*.dart` | 页面 |
| `ui/SongRow.kt` / `QualityChip.kt` / `RemoteImage.kt` / `MiniPlayer.kt` | `lib/widgets/*.dart` | 复用组件 |
| `ui/CaptchaScreen.kt` | `lib/pages/captcha_screen.dart` | webview_flutter 滑块桥 |
| 状态（ViewModel / 单例） | `lib/state/*.dart`（Provider + ChangeNotifier） | AuthStore / PlayerStore / FavoriteStore |

## 3. 锁定口径（从安卓真机验证结论固化，Dart 复刻不得改）

### 3.1 取址与签名
- 点歌自动取最高可用音质（Hi-Res > FLAC > 320 > 标准），仅手动降档尊重手动选择；不加音质开关。
- 取址走种子匿名通道；登录账号只用于收藏/上报等业务，不参与取址裁决；cookie 不带登录态 vip_token/vip_type。
- 采纳前校验 high/flac/320 回包若为 128k mp3 降级流（ext 非 FLAC 且 kb≤128）不采纳；`IsFreePart` 固定 `"1"`。
- std 通道云端全 `fail=['pkg']`，取址只能走 lite。

### 3.2 种子常量
- uuid `ccee62fe-6359-dbc7-f5d3-19adc8e2bfed`
- mid `222478160497362064137037891122236988049`
- dev `CG8F9X8CBN`；mac `02:00:00:00:00:00`；webgl `10599404703656929351`；dfid `4wyhhk3vuic60deulr1yrdnk`
- token `30a34c979707c51d5371e4593021b51bfeb11c24a2100399a84e00592034c8e6`
- userid `1496261100`

### 3.3 签名盐与 appid
- std appid `1005` / clientver `20489`；lite appid `3116` / clientver `11440`
- stdSalt `OIlwieks28dk2k092lksi2UIkp`；keySalt `57ae12eb6890223e355ccfcb74edf70d`
- liteSalt `LnT6xpN3khm36zse0QzvmgTZ3waWdRSA`；liteKeySalt `185672dd44712f60bb1736df5a377e82`
- webSalt `NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt`

### 3.4 已知排除项
- 付费/VIP 非会员服务端权益不可得完整高音质；不做付费墙绕过。
- 云端机房 IP 调 send_mobile_code 恒 20006；收藏种子凭证 `/v7/get_all_list` 回 20017；20018=appid 与 token 平台错配；20010=global_collection_id 误用 listid（应为 gid）。

## 4. 加密口径（KugouCrypto）

- `md5Hex(s)`：MD5 小写 hex。
- `aesEncrypt(text, tempKey)`：key = md5(tempKey) 的 32 hex 串按 UTF-8 作 32 字节；iv = 末 16 字符；AES/CBC/PKCS7；输出小写 hex。`aesDecrypt` 反向。
- `aesEncryptFixed(text, key, iv)` / `aesEncryptBase64(...)`：固定 key/iv 的 AES-CBC/PKCS7，hex 或 base64 输出。
- `rsaEncryptRaw(text, pem)`：RSA/ECB/NoPadding，明文在前末尾补零到模长，输出大写 hex。
- 风控 `rsaOaepEncrypt(plain, spkiHex)`：RSA-OAEP-SHA256，输出 hex；`aesCbcRaw(key, iv, text)`：AES-128-CBC/PKCS7，hex；`hexToBytes` / `hexToBase64`。
- 风控 IV ASCII `kugousecurity123`；风控 SPKI hex 常量见安卓 `KugouCrypto.riskSpkiHex`（2048 位）。

## 5. 阶段交付

1. 骨架 + 主题 + 路由 + 模型 / Prefs / 加密签名底层（本目录先落 Dart 源码）。
2. 音源 API 层，先跑通搜索 / 列表 / 歌词 / 取址出声。
3. 播放器：队列、后台、锁屏控件、迷你栏、全屏页。
4. 登录 / 云收藏 / 历史上报 / 风控滑块。
5. 页面与组件打磨、下载、双端打包。

## 6. 环境与编译（最终在 Mac 上）

云端 vm 无 Flutter / Android SDK / iOS SDK，只产出 Dart 源码；编译、签名、真机安装均在 MacBook 上完成。

```bash
# 1) 装 Flutter stable（含 Dart），并确认 Xcode 命令行工具、Android SDK 已就位
flutter --version

# 2) 进入本工程目录，补齐 android/ ios/ 双端壳（不覆盖 lib/ 与 pubspec.yaml）
cd flutter
flutter create . --org cn.moetune --project-name moetune

# 3) 拉依赖、静态分析
flutter pub get
flutter analyze

# 4) 真机运行（先连 iPhone 或安卓真机）
flutter run
```

> 注意：`flutter create .` 会生成默认 `android/`、`ios/` 壳；生成后按第 1 节改 applicationId / bundleId，并在 Xcode 选 Personal Team 自签。免费自签签名 7 天过期需重签。
