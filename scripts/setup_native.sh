#!/usr/bin/env bash
# 元音（MoeTune）原生工程配置脚本（在 Mac 本地 Flutter 工程根目录执行一次，可重复运行）。
# 作用：对齐双端包名、显示名、写入 iOS 后台音频模式。
# 安卓 Manifest 的权限 / Service / Receiver 组件块需按 NATIVE_SETUP.md 手动粘贴。
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
echo "工程根: $ROOT"

ANDROID_APP_ID="cn.moetune.music"
IOS_BUNDLE_ID="cn.moetune.app"
APP_NAME="元音"

# 1. Android applicationId / namespace
GRADLE="$ROOT/android/app/build.gradle.kts"
[ -f "$GRADLE" ] || GRADLE="$ROOT/android/app/build.gradle"
if [ -f "$GRADLE" ]; then
  sed -i '' -E "s/applicationId *= *\"[^\"]*\"/applicationId = \"$ANDROID_APP_ID\"/" "$GRADLE"
  sed -i '' -E "s/namespace *= *\"[^\"]*\"/namespace = \"$ANDROID_APP_ID\"/" "$GRADLE"
  # 对齐插件要求：compileSdk 取最高（36，满足 webview/shared_preferences/sqflite/audio_service），
  # targetSdk 保持 34，minSdk 24；兼容 .kts 与 groovy 两种写法。
  sed -i '' -E "s/^([[:space:]]*minSdk(Version)?[ =]+).*/\124/" "$GRADLE"
  sed -i '' -E "s/^([[:space:]]*targetSdk(Version)?[ =]+).*/\134/" "$GRADLE"
  sed -i '' -E "s/^([[:space:]]*compileSdk(Version)?[ =]+).*/\136/" "$GRADLE"
  echo "[Android] applicationId / namespace / SDK -> $ANDROID_APP_ID, min24 target34 compile36"
else
  echo "[Android] 未找到 android/app/build.gradle(.kts)，跳过（首次 flutter create 后再跑）"
fi

# 2. Android 显示名（app_name）
STRINGS="$ROOT/android/app/src/main/res/values/strings.xml"
if [ -f "$STRINGS" ]; then
  if grep -q 'name="app_name"' "$STRINGS"; then
    sed -i '' -E "s/(<string name=\"app_name\">)[^<]*(<\/string>)/\1$APP_NAME\2/" "$STRINGS"
  else
    sed -i '' "s#</resources>#    <string name=\"app_name\">$APP_NAME</string>\n</resources>#" "$STRINGS"
  fi
  echo "[Android] 显示名 -> $APP_NAME"
else
  mkdir -p "$(dirname "$STRINGS")"
  printf '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <string name="app_name">%s</string>\n</resources>\n' "$APP_NAME" > "$STRINGS"
  echo "[Android] 创建 strings.xml，显示名 -> $APP_NAME"
fi

# 3. iOS bundleId（Debug / Release / Profile 三处）
PBX="$ROOT/ios/Runner.xcodeproj/project.pbxproj"
if [ -f "$PBX" ]; then
  sed -i '' "s/PRODUCT_BUNDLE_IDENTIFIER = [^;]*;/PRODUCT_BUNDLE_IDENTIFIER = $IOS_BUNDLE_ID;/g" "$PBX"
  echo "[iOS] PRODUCT_BUNDLE_IDENTIFIER -> $IOS_BUNDLE_ID"
else
  echo "[iOS] 未找到 project.pbxproj，跳过（首次 flutter create 后再跑）"
fi

# 4. Info.plist 后台音频模式 + 显示名（幂等）
PLIST="$ROOT/ios/Runner/Info.plist"
if [ -f "$PLIST" ]; then
  if plutil -p "$PLIST" 2>/dev/null | grep -q UIBackgroundModes; then
    echo "[iOS] Info.plist 已存在 UIBackgroundModes，跳过"
  else
    plutil -insert UIBackgroundModes -json '["audio"]' "$PLIST"
    echo "[iOS] Info.plist 已加入 audio 后台模式"
  fi
  plutil -insert CFBundleDisplayName -string "$APP_NAME" "$PLIST" 2>/dev/null \
    || plutil -replace CFBundleDisplayName -string "$APP_NAME" "$PLIST"
  echo "[iOS] 显示名 -> $APP_NAME"
else
  echo "[iOS] 未找到 Info.plist，跳过"
fi

# 5. Android Manifest：权限 / AudioServiceActivity / 前台服务 / 媒体按键接收器（幂等）
# 5a. 递归清理历史遗留的同名通知剪影 xml，避免与 PNG 撞名触发 Duplicate resources
find "$ROOT/android" -name "ic_stat_notification.xml" -type f -delete 2>/dev/null
echo "[Android] 已递归扫描并清理残留通知剪影 xml"
PYMAN="$ROOT/scripts/setup_android_manifest.py"
if [ -f "$PYMAN" ]; then
  python3 "$PYMAN" "$ROOT"
else
  echo "[Android] 未找到 setup_android_manifest.py，跳过 Manifest 注入"
fi

# 6. 清理 flutter create 生成的默认 widget_test（引用模板 MyApp，本工程无单测）
TESTFILE="$ROOT/test/widget_test.dart"
if [ -f "$TESTFILE" ] && grep -q "MyApp" "$TESTFILE"; then
  rm -f "$TESTFILE"
  echo "[Test] 已移除默认模板 test/widget_test.dart"
fi

echo "完成。"
