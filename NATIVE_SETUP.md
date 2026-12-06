# MoeTune Flutter 原生配置与打包指引

云端源码 zip **不含** `android/`、`ios/` 原生目录（由 Mac 本地 `flutter create` 生成）。
以下操作都在 Mac 本地工程根 `~/MoeTune-flutter/flutter` 内完成。

## 一、一键脚本（包名 + iOS 后台模式）

先跑脚本，自动对齐双端包名、写入 iOS 后台音频模式（可重复执行，幂等）：

```bash
cd ~/MoeTune-flutter/flutter && bash scripts/setup_native.sh
```

脚本会做：

| 平台 | 项 | 目标值 |
| --- | --- | --- |
| Android | `applicationId` / `namespace` | `cn.moetune.music` |
| Android | `minSdk` / `targetSdk` / `compileSdk` | `24` / `34` / `36` |
| Android | 显示名（`strings.xml` `app_name`） | `元音` |
| Android | Manifest 权限 / Activity / 服务 / 接收器 | 脚本自动注入（见第二节） |
| iOS | `PRODUCT_BUNDLE_IDENTIFIER`（Debug/Release/Profile） | `cn.moetune.app` |
| iOS | 显示名（`CFBundleDisplayName`） | `元音` |
| iOS | `Info.plist` → `UIBackgroundModes` | `audio` |

> 包名（applicationId / bundleId）保持 `cn.moetune.*` 不变；改的只是桌面显示名。
> Dart 包标识符 `pubspec.yaml` 的 `name: moetune` 也保留，避免破坏 `package:moetune/...` 引用与本地收藏前缀。

## 二、Android Manifest（脚本自动注入，无需手动粘贴）

`setup_native.sh` 第 5 步会调用 `scripts/setup_android_manifest.py`，幂等改写
`android/app/src/main/AndroidManifest.xml`（重复运行不会重复插入）：

- 补齐 7 项权限：`INTERNET`、`ACCESS_NETWORK_STATE`、`WAKE_LOCK`、
  `POST_NOTIFICATIONS`、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_MEDIA_PLAYBACK`、
  `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`；
- 启动 Activity 指向自定义 `.MainActivity`（继承 audio_service 的
  `AudioServiceActivity`），其 `onCreate` 预置高重要性媒体渠道
  （`IMPORTANCE_DEFAULT` + `VISIBILITY_PUBLIC`），避免系统把渠道归为静默、
  提醒方式默认不落锁屏；脚本按既有 Kotlin/Java 源集生成/覆盖该类；
- 注入 `AudioService` 前台服务（`foregroundServiceType=mediaPlayback`）与
  `MediaButtonReceiver` 媒体按键接收器；
- 根标签补 `xmlns:tools`，`application` 开 `usesCleartextTraffic`（接口有 http 混用）。

> 注意：渠道重要性在渠道首次创建后不可由 App 更改。已按低重要性建好旧渠道的
> 设备需**卸载重装**才会按新默认走；新装/清数据后的设备直接生效。

> 首次 `flutter create` 生成安卓壳后，跑一次 `bash scripts/setup_native.sh` 即可；
> 脚本找不到 Manifest 时会提示跳过，不会报错中断。

### 本地补丁插件：third_party/audio_service

`audio_service` 以本地 path 依赖放在 `third_party/audio_service/`（0.18.19 源码），
不是 pub 在线版本。唯一原生改动在 `AudioService.java#toKeyCode()`：原版把播放/暂停
劫持到旁路键码 `KEYCODE_MUTE` / `KEYCODE_MEDIA_RECORD`，OriginOS 锁屏不投递这两个
键码，按钮点击落回 contentIntent 跳 App；补丁改回标准 `KEYCODE_MEDIA_PLAY` /
`KEYCODE_MEDIA_PAUSE`，与上下首同属标准媒体键。标准播放/暂停键回调走 `onClick`
toggle，已在 `lib/player/audio_handler.dart` 接好。

> 升级 audio_service 时需重新合入这处键码补丁；不要把 pubspec 改回 `^0.18.x`，
> 否则本地补丁丢失。

### 对照清单（排查时核对，无需手写）

权限（`<manifest>` 下、`<application>` 外）：

```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
<uses-permission android:name="android.permission.WAKE_LOCK" />
<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK" />
<uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS" />
```

Activity 指向自定义 `.MainActivity`（保留原有 `exported="true"` 与 MAIN/LAUNCHER 过滤器）：

```xml
android:name=".MainActivity"
```

`MainActivity` 继承 `com.ryanheise.audioservice.AudioServiceActivity`，
`onCreate` 里调用 `ensureMediaChannel()` 预置渠道
`cn.moetune.music.channel.audio`（`IMPORTANCE_DEFAULT` + `VISIBILITY_PUBLIC`）。

Service 与 Receiver（`<application>` 内）：

```xml
<service
    android:name="com.ryanheise.audioservice.AudioService"
    android:foregroundServiceType="mediaPlayback"
    android:exported="true"
    tools:ignore="Instantiatable">
    <intent-filter>
        <action android:name="android.media.browse.MediaBrowserService" />
    </intent-filter>
</service>

<receiver
    android:name="com.ryanheise.audioservice.MediaButtonReceiver"
    android:exported="true"
    tools:ignore="Instantiatable">
    <intent-filter>
        <action android:name="android.intent.action.MEDIA_BUTTON" />
    </intent-filter>
</receiver>
```

> Android 12+ 后台拉起前台服务受限；暂停时若系统掐服务，可后续在 `AudioServiceConfig`
> 里设 `androidStopForegroundOnPause: false`，或引导用户关闭电池优化。

## 三、iOS 后台模式（脚本已处理，兜底手动）

文件：`ios/Runner/Info.plist`，在 `<dict>` 内确认有：

```xml
<key>UIBackgroundModes</key>
<array>
    <string>audio</string>
</array>
```

## 四、版本号

- 版本统一在 `pubspec.yaml` 的 `version: 1.1.0+245`（`版本名+版本号`）。
- Android `versionCode` 取 `+` 后数字；iOS 构建号由 Xcode 同步。

## 五、启动图标

图标源已替换为元音 1024 主图：`assets/icon/launcher.png`，配置见 `pubspec.yaml` 的
`flutter_launcher_icons` 段。首次或换图后生成双端图标：

```bash
cd ~/MoeTune-flutter/flutter && dart run flutter_launcher_icons
```

> iOS 桌面图标有缓存，生成后需删掉旧 App 重装才显示新图标。

兜底：`assets/icon/yuan-source/` 内附整套成品尺寸（安卓 `res/mipmap-*` 与 iOS
`AppIcon.appiconset`）。若自动裁切结果不理想，可把对应目录手动覆盖到
`android/app/src/main/res/` 和 `ios/Runner/Assets.xcassets/AppIcon.appiconset`。

## 六、构建 / 运行

### 真机调试（iOS / Android 任选设备）

```bash
cd ~/MoeTune-flutter/flutter && flutter pub get && flutter run
```

### Android  release 包

```bash
flutter build apk --release
```

产物：`build/app/outputs/flutter-apk/app-release.apk`。

### iOS release

```bash
flutter build ios --release
```

再用 Xcode 打开 `ios/Runner.xcworkspace`，Archive 出包。

## 七、签名注意事项

- 当前为免费 Apple Personal Team：真机自签 / 侧载，证书 **7 天过期**，过期需重新签名安装。
- 免费账号不能上架 App Store；Bundle ID 需在个人团队下唯一。
- Android release 若要上架需配自己的 keystore；调试包用默认 debug 签名即可装机。

## 八、当前未接（后续阶段）

- 锁屏卡片上的「播放模式」自定义按键下发到媒体会话（收藏爱心已在 v252 接通：
  Dart 侧 `favorite` 自定义动作经 `customAction` 回调切换收藏，实心 / 空心两套
  vector 图标 `ic_action_favorite` / `ic_action_favorite_border` 由
  `setup_android_manifest.py` 同步到 `res/drawable/`）。
- 歌词副标题高频刷新节流。
