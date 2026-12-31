#!/bin/bash
# 车机版（FCE 车机 / armeabi-v7a / 横屏）出包脚本。
# 用法：scripts/build_car.sh <构建号，如 1381> [输出目录]
# 做的事：临时给 MainActivity 加 android:screenOrientation="landscape" → flutter build（CAR_BUILD=true）
#        → 还原 Manifest → 把 apk 拷成 yuanyin_car_<构建号>_v7a.apk。
# 车机版更新只认 release 里带 `_car` 的 apk（见 lib/util/app_update.dart 的 kCarBuild）。
set -euo pipefail
cd "$(dirname "$0")/.."
N="${1:?用法: scripts/build_car.sh <构建号> [输出目录]}"
OUT="${2:-..}"
export PATH="$HOME/flutter/bin:$PATH"
MAN=android/app/src/main/AndroidManifest.xml
BAK="$(mktemp)"
cp "$MAN" "$BAK"
restore() { cp "$BAK" "$MAN"; rm -f "$BAK"; }
trap restore EXIT
python3 - "$MAN" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
old = 'android:name=".MainActivity"'
if 'android:screenOrientation' not in s.split('android:name=".MainActivity"', 1)[1].split('>', 1)[0]:
    s = s.replace(old, old + '\n            android:screenOrientation="landscape"', 1)
    open(p, 'w').write(s)
PY
flutter build apk --release --target-platform android-arm \
  --build-number "$N" \
  --dart-define=CAR_BUILD=true --dart-define=APP_BUILD="$N"
cp build/app/outputs/flutter-apk/app-release.apk "$OUT/yuanyin_car_${N}_v7a.apk"
echo "done: $OUT/yuanyin_car_${N}_v7a.apk"
