# 元音 MoeTune

自用的酷狗接口音乐客户端，Flutter 单源码。**Android 为主，iOS 侧载版同源**。

- Hi-Res 24bit：`quality=high` + 任意 hash 即回 24bit，回包 `hash == hash_high` 判定，再读 FLAC 头位深二次校正
- 手机横屏播放页铺满（`windowLayoutInDisplayCutoutMode=shortEdges` + `immersiveSticky`）
- 应用内更新：读本仓库最新 release，手机端自动弹更新卡片
- 取址加固：同档失败重试一次、CDN 不通自动换 `backupUrl`、音质胶囊里带「音质诊断」

## 构建（Android）

```bash
flutter pub get
flutter build apk --release --build-number 2390 --target-platform android-arm64
```

产物：`build/app/outputs/flutter-apk/app-release.apk`（约 26MB）

## 发版流程（手机端靠这个自动提示更新）

1. 改 `lib/util/app_update.dart` 里的 `kAppBuild`，跟 `--build-number` 写成同一个数；
2. 打包装机验证；
3. 建 tag（`v2390`）并在 GitHub Release 里挂上 apk；
4. 已装旧版的手机冷启动 1.5 秒后弹「发现新版本」，点「立即更新」直接下载并拉起系统安装器。

App 读的是：

```
GET https://api.github.com/repos/3884634611-cloud/moetune/releases/latest
```

取 `tag_name` 里的数字与本地 `kAppBuild` 比大小，取 `assets` 里第一个 `.apk` 的
`browser_download_url` 下载。检查间隔 6 小时，**长按首页标题「元音」= 手动检查更新**。

> Release 必须 public 且挂了 apk，否则手机端拿不到下载地址。

## 音质怎么会掉

播放页点音质胶囊 →「音质诊断」，会列出这次请求走了哪档、回包 `hash` 是否等于
`hash_high`、FLAC 真实位深、实际播放地址。三种情况：

1. 曲库没 24bit 母带 → 服务端回 16bit FLAC 或 320k mp3，诊断里 `hash_high` 为空；
2. 请求超时/降级 → 诊断里 `high重试后无` 之类；
3. 播的是本地已下载文件 → 按下载时档位，不重新解析。

## 目录

- `lib/` Flutter 逻辑（net / pages / player / state / widgets / util）
- `android/` 壳工程；`MainActivity.kt` 有屏幕常亮（`cn.moetune.music/screen`）与
  `installApk` / `openUrl`，`res/xml/file_paths.xml` 是 FileProvider 配置
- `third_party/audio_service` 本地补丁版（修 OriginOS 锁屏按键被旁路键码拦截）
- `assets/` 图标与静态资源
