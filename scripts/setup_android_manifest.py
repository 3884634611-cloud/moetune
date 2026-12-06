#!/usr/bin/env python3
"""幂等改写 Flutter 安卓原生配置：
- AndroidManifest.xml：补齐后台播放 / 网络 / 通知权限，启动 Activity 改为
  audio_service 的 AudioServiceActivity，注入 AudioService 前台服务与
  MediaButtonReceiver 接收器；
- res/values/styles.xml（或 themes.xml）：状态栏底色 + 深色图标兜底。
可重复运行，已存在的项不重复插入。
"""
import os
import re
import shutil
import sys

ROOT = sys.argv[1] if len(sys.argv) > 1 else os.getcwd()
MANIFEST = os.path.join(ROOT, "android", "app", "src", "main", "AndroidManifest.xml")
RES_VALUES = os.path.join(ROOT, "android", "app", "src", "main", "res", "values")
SRC_MAIN = os.path.join(ROOT, "android", "app", "src", "main")

PKG = "cn.moetune.music"
CHANNEL_ID = "cn.moetune.music.channel.audio"
RES_SOURCE = os.path.join(ROOT, "scripts", "android_res")
LAUNCHER_SRC = os.path.join(ROOT, "assets", "icon", "yuan-source", "android", "res")

PERMISSIONS = [
    "android.permission.INTERNET",
    "android.permission.ACCESS_NETWORK_STATE",
    "android.permission.WAKE_LOCK",
    "android.permission.POST_NOTIFICATIONS",
    "android.permission.FOREGROUND_SERVICE",
    "android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK",
    "android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
]

SERVICE_BLOCK = """        <service
            android:name="com.ryanheise.audioservice.AudioService"
            android:foregroundServiceType="mediaPlayback"
            android:exported="true"
            tools:ignore="Instantiatable">
            <intent-filter>
                <action android:name="android.media.browse.MediaBrowserService" />
            </intent-filter>
        </service>
"""

RECEIVER_BLOCK = """        <receiver
            android:name="com.ryanheise.audioservice.MediaButtonReceiver"
            android:exported="true"
            tools:ignore="Instantiatable">
            <intent-filter>
                <action android:name="android.intent.action.MEDIA_BUTTON" />
            </intent-filter>
        </receiver>
"""

KOTLIN_MAIN = """package __PKG__

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity

class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ensureMediaChannel()
    }

    private fun ensureMediaChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val mgr = getSystemService(NotificationManager::class.java)
        if (mgr.getNotificationChannel(CHANNEL) != null) return
        val channel = NotificationChannel(
            CHANNEL, "音乐播放", NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "音乐播放控制"
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
            enableLights(false)
        }
        mgr.createNotificationChannel(channel)
    }

    companion object {
        private const val CHANNEL = "__CHANNEL__"
    }
}
"""

JAVA_MAIN = """package __PKG__;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.os.Build;
import android.os.Bundle;
import androidx.annotation.Nullable;
import com.ryanheise.audioservice.AudioServiceActivity;

public class MainActivity extends AudioServiceActivity {
    @Override
    protected void onCreate(@Nullable Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        ensureMediaChannel();
    }

    private void ensureMediaChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        NotificationManager mgr = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (mgr.getNotificationChannel(CHANNEL) != null) return;
        NotificationChannel channel = new NotificationChannel(
            CHANNEL, "音乐播放", NotificationManager.IMPORTANCE_DEFAULT);
        channel.setDescription("音乐播放控制");
        channel.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        channel.setShowBadge(false);
        channel.setSound(null, null);
        channel.enableVibration(false);
        channel.enableLights(false);
        mgr.createNotificationChannel(channel);
    }

    private static final String CHANNEL = "__CHANNEL__";
}
"""


def patch_manifest():
    if not os.path.isfile(MANIFEST):
        print("[Android] 未找到 AndroidManifest.xml，跳过（首次 flutter create 后再跑）")
        return

    with open(MANIFEST, "r", encoding="utf-8") as f:
        xml = f.read()
    original = xml

    # 1. 权限：缺什么补什么，插入到 <application 之前
    app_idx = xml.find("<application")
    for perm in PERMISSIONS:
        if perm in xml:
            continue
        line = f'    <uses-permission android:name="{perm}" />\n'
        if app_idx >= 0:
            xml = xml[:app_idx] + line + xml[app_idx:]
        else:
            xml = xml + "\n" + line
        app_idx = xml.find("<application")

    # 2. manifest 根标签补 xmlns:tools
    if "xmlns:tools" not in xml:
        xml = re.sub(
            r"(<manifest\b)([^>]*)>",
            r'\1\2 xmlns:tools="http://schemas.android.com/tools">',
            xml,
            count=1,
        )

    # 3. 启动 Activity 指向自定义 .MainActivity（继承 AudioServiceActivity，
    #    由 patch_main_activity 生成；兼容旧的插件 Activity / 旧 MainActivity 名）
    xml = re.sub(
        r'android:name="(?:com\.ryanheise\.audioservice\.AudioServiceActivity|\.[A-Za-z0-9_]*MainActivity|[A-Za-z0-9_.]*MainActivity)"',
        'android:name=".MainActivity"',
        xml,
        count=1,
    )

    # 4. application 允许明文 HTTP（接口存在 http gateway 混用）
    if "usesCleartextTraffic" not in xml:
        xml = re.sub(
            r"(<application\b)([^>]*)>",
            r'\1\2 android:usesCleartextTraffic="true">',
            xml,
            count=1,
        )

    # 4.1 application 显示名统一指向 @string/app_name（由 setup_native.sh 写为「元音」），
    #     避免 flutter create 模板把 label 写死成旧字符串导致桌面名不跟随。
    app_tag = re.search(r"<application\b[^>]*>", xml, flags=re.S)
    if app_tag:
        tag = app_tag.group(0)
        if "android:label" in tag:
            new_tag = re.sub(r'android:label="[^"]*"', 'android:label="@string/app_name"', tag)
        else:
            new_tag = tag[:-1].rstrip() + ' android:label="@string/app_name">'
        # 图标统一指向自适应图标 mipmap（anydpi-v26 xml 优先），
        # 避免壳模板残留旧粉色 launcher 引用。
        if "android:icon" in new_tag:
            new_tag = re.sub(r'android:icon="[^"]*"', 'android:icon="@mipmap/ic_launcher"', new_tag)
        else:
            new_tag = new_tag[:-1].rstrip() + ' android:icon="@mipmap/ic_launcher">'
        if "android:roundIcon" in new_tag:
            new_tag = re.sub(r'android:roundIcon="[^"]*"', 'android:roundIcon="@mipmap/ic_launcher_round"', new_tag)
        else:
            new_tag = new_tag[:-1].rstrip() + ' android:roundIcon="@mipmap/ic_launcher_round">'
        xml = xml[:app_tag.start()] + new_tag + xml[app_tag.end():]

    # 5. 注入 service / receiver（按完整类名去重，避免被 AudioServiceActivity 子串误命中）
    close = xml.rfind("</application>")
    if close >= 0:
        if 'android:name="com.ryanheise.audioservice.AudioService"' not in xml:
            xml = xml[:close] + SERVICE_BLOCK + "\n" + xml[close:]
            close = xml.rfind("</application>")
        if 'android:name="com.ryanheise.audioservice.MediaButtonReceiver"' not in xml:
            xml = xml[:close] + RECEIVER_BLOCK + "\n" + xml[close:]

    if xml != original:
        with open(MANIFEST, "w", encoding="utf-8") as f:
            f.write(xml)
        print("[Android] Manifest 已写入权限 / AudioServiceActivity / 服务 / 接收器")
    else:
        print("[Android] Manifest 已是最新，无需改动")


def patch_main_activity():
    """生成/覆盖 MainActivity：继承 AudioServiceActivity，并在 onCreate 预置
    高重要性媒体渠道（IMPORTANCE_DEFAULT + 锁屏公开），避免系统把渠道归为
    静默、提醒方式默认不落锁屏。兼容既有 Kotlin / Java 源集。
    """
    existing = None
    lang = "kt"
    for sub, ext in (("kotlin", "kt"), ("java", "java")):
        base = os.path.join(SRC_MAIN, sub)
        if not os.path.isdir(base):
            continue
        for dirpath, _, files in os.walk(base):
            for fn in files:
                if fn == "MainActivity." + ext:
                    existing = os.path.join(dirpath, fn)
                    lang = ext
                    break
            if existing:
                break
        if existing:
            break

    if existing is None:
        lang = "kt"

    ext = "kt" if lang == "kt" else "java"
    lang_dir = "kotlin" if lang == "kt" else "java"
    rel = PKG.replace(".", "/")
    new_path = os.path.join(SRC_MAIN, lang_dir, rel, "MainActivity." + ext)

    # 删除旧包路径下残留的 MainActivity，避免两个同名类冲突
    if existing and os.path.abspath(existing) != os.path.abspath(new_path):
        os.remove(existing)

    template = KOTLIN_MAIN if lang == "kt" else JAVA_MAIN
    content = template.replace("__PKG__", PKG).replace("__CHANNEL__", CHANNEL_ID)

    if os.path.isfile(new_path):
        with open(new_path, "r", encoding="utf-8") as f:
            if f.read() == content:
                print("[Android] MainActivity 已是最新，无需改动")
                return
    os.makedirs(os.path.dirname(new_path), exist_ok=True)
    with open(new_path, "w", encoding="utf-8") as f:
        f.write(content)
    print(f"[Android] MainActivity({lang}) 已写入：继承 AudioServiceActivity + 预置媒体渠道")


def patch_styles():
    path = None
    for name in ("styles.xml", "themes.xml"):
        candidate = os.path.join(RES_VALUES, name)
        if os.path.isfile(candidate):
            path = candidate
            break
    if path is None:
        print("[Android] 未找到 styles.xml/themes.xml，跳过状态栏原生兜底")
        return

    with open(path, "r", encoding="utf-8") as f:
        xml = f.read()
    original = xml

    def fix_block(match):
        block = match.group(0)
        sb = '<item name="android:statusBarColor">@android:color/transparent</item>'
        # statusBarColor：存在则替换为透明，不存在则追加
        if "android:statusBarColor" in block:
            block = re.sub(
                r'<item name="android:statusBarColor">[^<]*</item>', sb, block
            )
        else:
            block = block.replace("</style>", "        " + sb + "\n    </style>")
        # windowLightStatusBar：缺失才插入
        if "android:windowLightStatusBar" not in block:
            block = block.replace(
                "</style>",
                '        <item name="android:windowLightStatusBar">true</item>\n    </style>',
            )
        return block

    xml = re.sub(r"<style\b[^>]*>.*?</style>", fix_block, xml, flags=re.S)

    if xml != original:
        with open(path, "w", encoding="utf-8") as f:
            f.write(xml)
        print("[Android] styles 已写入状态栏底色 / 深色图标")
    else:
        print("[Android] styles 状态栏已是最新，无需改动")


def copy_notification_icon():
    """把通知剪影各密度 PNG 同步进安卓壳 res/drawable-*，并在默认
    res/drawable/ 放一份兜底。剪影取 App 图标单色层 alpha、白色填充，
    SystemUI 会按规则单色着色；通知小图标不能用彩色 launcher（会被压成灰块）。"""
    if not os.path.isdir(RES_SOURCE):
        print("[Android] 通知剪影源目录缺失，跳过")
        return
    res_main = os.path.join(SRC_MAIN, "res")
    default_drawable = os.path.join(res_main, "drawable")
    os.makedirs(default_drawable, exist_ok=True)
    # 递归清理上一版剪影残留（xml / 旧粉色 png 一并删除）；同名资源
    # 跨格式或跨目录并存会触发 aapt "Duplicate resources" 或命中旧图。
    for base in (res_main, RES_SOURCE):
        if not os.path.isdir(base):
            continue
        for root, _dirs, files in os.walk(base):
            for fn in files:
                if fn.startswith("ic_stat_notification"):
                    stale = os.path.join(root, fn)
                    os.remove(stale)
                    print(f"[Android] 清理旧剪影残留 {stale}")
    count = 0
    fallback = None
    for dpi in sorted(os.listdir(RES_SOURCE)):
        src_dir = os.path.join(RES_SOURCE, dpi)
        if not os.path.isdir(src_dir) or not dpi.startswith("drawable-"):
            # 只同步 drawable-<密度> 目录；跳过裸 drawable/ 等历史残留，
            # 避免旧 vector xml 被一并拷入壳 res 与 PNG 同名冲突。
            continue
        dst_dir = os.path.join(res_main, dpi)
        os.makedirs(dst_dir, exist_ok=True)
        for fn in os.listdir(src_dir):
            shutil.copy2(os.path.join(src_dir, fn), os.path.join(dst_dir, fn))
            count += 1
            if dpi == "drawable-xhdpi":
                fallback = os.path.join(src_dir, fn)
    if fallback:
        shutil.copy2(fallback, os.path.join(default_drawable, "ic_stat_notification.png"))
        count += 1
    print(f"[Android] 通知剪影图标已同步 {count} 个文件到 res/drawable-*")


def copy_launcher_icon():
    """全量同步自适应图标到壳 res/mipmap-*。

    Android 8.0+ 系统优先使用 mipmap-anydpi-v26 的 adaptive-icon xml
    （background/foreground/monochrome），而不是密度目录里的 ic_launcher.png。
    只刷密度 png 会被 anydpi xml 旁路；旧粉自适应图标残留会被 OriginOS
    提取成通知角标圆底颜色。因此整目录覆盖 xml + 全部 png，并清掉壳内旧残留。
    """
    if not os.path.isdir(LAUNCHER_SRC):
        print("[Android] launcher 源目录缺失，跳过")
        return
    res_main = os.path.join(SRC_MAIN, "res")
    # 1. 清理壳 mipmap 下所有 launcher 相关旧文件（xml / png / webp），避免旧粉残留占档。
    for root, _dirs, files in os.walk(res_main):
        if os.path.basename(root).startswith("mipmap"):
            for fn in files:
                if fn.startswith("ic_launcher"):
                    stale = os.path.join(root, fn)
                    os.remove(stale)
                    print(f"[Android] 清理旧 launcher 残留 {stale}")
    # 2. 整目录同步云端青绿自适应图标（anydpi xml + 各密度 background/foreground/monochrome/round/png）。
    count = 0
    for dpi in sorted(os.listdir(LAUNCHER_SRC)):
        src_dir = os.path.join(LAUNCHER_SRC, dpi)
        if not os.path.isdir(src_dir) or not dpi.startswith("mipmap"):
            continue
        dst_dir = os.path.join(res_main, dpi)
        os.makedirs(dst_dir, exist_ok=True)
        for fn in os.listdir(src_dir):
            shutil.copy2(os.path.join(src_dir, fn), os.path.join(dst_dir, fn))
            count += 1
    print(f"[Android] launcher 自适应图标已全量同步 {count} 个文件到 res/mipmap-*")


def copy_action_icons():
    """同步媒体会话动作图标（收藏实心 / 空心爱心等 vector drawable）到壳 res/drawable/。

    动作图标是单色 vector xml，SystemUI 按通知配色着色；与密度剪影 png 分目录存放，
    互不冲突。同名文件整覆盖，保留旧版本号切换所需的实心 / 空心两套资源。
    """
    src_dir = os.path.join(RES_SOURCE, "drawable")
    if not os.path.isdir(src_dir):
        print("[Android] 动作图标源目录缺失，跳过")
        return
    res_main = os.path.join(SRC_MAIN, "res")
    dst_dir = os.path.join(res_main, "drawable")
    os.makedirs(dst_dir, exist_ok=True)
    count = 0
    for fn in sorted(os.listdir(src_dir)):
        if fn.lower().endswith(".xml"):
            shutil.copy2(os.path.join(src_dir, fn), os.path.join(dst_dir, fn))
            count += 1
    print(f"[Android] 媒体动作图标已同步 {count} 个 vector 到 res/drawable/")


def write_keep_xml():
    """资源裁剪白名单：通知动作图标在 Dart/原生层均以字符串经
    Resources.getIdentifier 反射引用，静态引用分析看不到，release 资源
    裁剪会把它们误判为无用资源删掉，导致通知/锁屏按钮回退成剪影音符。
    这里把这些 drawable 显式 keep 住（shrinkResources 开启时生效，未开启也无害）。
    """
    keep_dir = os.path.join(SRC_MAIN, "res", "raw")
    os.makedirs(keep_dir, exist_ok=True)
    keep_path = os.path.join(keep_dir, "keep.xml")
    keepables = [
        "drawable/audio_service_stop",
        "drawable/audio_service_pause",
        "drawable/audio_service_play_arrow",
        "drawable/audio_service_skip_next",
        "drawable/audio_service_skip_previous",
        "drawable/audio_service_fast_forward",
        "drawable/audio_service_fast_rewind",
        "drawable/ic_action_favorite",
        "drawable/ic_action_favorite_border",
        "drawable/ic_action_repeat",
        "drawable/ic_action_repeat_one",
        "drawable/ic_action_shuffle",
        "drawable/ic_stat_notification",
    ]
    body = ", ".join("@" + k for k in keepables)
    content = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<resources xmlns:tools="http://schemas.android.com/tools"\n'
        f'    tools:keep="{body}" />\n'
    )
    with open(keep_path, "w", encoding="utf-8") as f:
        f.write(content)
    print(f"[Android] 通知动作图标 keep 白名单已写入 res/raw/keep.xml（{len(keepables)} 项）")


def patch_gradle_release():
    """release 块显式关闭混淆与资源裁剪。本工程大量使用字符串反射取资源、
    插件桥接走反射，R8/资源裁剪容易把动作图标和桥接类裁掉；debug 正常、
    release 按钮变音符即此原因。兼容 build.gradle.kts 与 groovy 两种写法。
    重组 release 块时统一缩进，保留原有 signingConfig / 注释，剔除旧开关行。
    """
    for name, ext in (("build.gradle.kts", "kts"), ("build.gradle", "groovy")):
        gradle = os.path.join(ROOT, "android", "app", name)
        if not os.path.isfile(gradle):
            continue
        with open(gradle, "r", encoding="utf-8") as f:
            xml = f.read()
        original = xml

        if ext == "kts":
            flag_keys = ("isMinifyEnabled", "isShrinkResources")
            flags = [("isMinifyEnabled", "false"), ("isShrinkResources", "false")]
            fmt = lambda k, v: f"{k} = {v}"
        else:
            flag_keys = ("minifyEnabled", "shrinkResources")
            flags = [("minifyEnabled", "false"), ("shrinkResources", "false")]
            fmt = lambda k, v: f"{k} {v}"

        m = re.search(r"release\s*\{([^}]*)\}", xml, flags=re.S)
        if m:
            kept = []
            for raw in m.group(1).splitlines():
                line = raw.strip()
                if not line:
                    continue
                if any(line.startswith(key) for key in flag_keys):
                    continue
                kept.append(line)
            for k, v in flags:
                kept.append(fmt(k, v))
            body = "\n".join(f"            {ln}" for ln in kept)
            new_block = f"\n{body}\n        "
            xml = xml[:m.start(1)] + new_block + xml[m.end(1):]
        else:
            if ext == "kts":
                block = (
                    "    buildTypes {\n"
                    "        release {\n"
                    "            signingConfig = signingConfigs.getByName(\"debug\")\n"
                    "            isMinifyEnabled = false\n"
                    "            isShrinkResources = false\n"
                    "        }\n"
                    "    }\n"
                )
            else:
                block = (
                    "    buildTypes {\n"
                    "        release {\n"
                    "            signingConfig signingConfigs.debug\n"
                    "            minifyEnabled false\n"
                    "            shrinkResources false\n"
                    "        }\n"
                    "    }\n"
                )
            xml = xml.replace("android {", "android {\n" + block, 1)

        if xml != original:
            with open(gradle, "w", encoding="utf-8") as f:
                f.write(xml)
            print(f"[Android] {name} release 块已关闭 minify / shrinkResources")
        else:
            print(f"[Android] {name} release 混淆/裁剪已是关闭状态")
        return


def main():
    copy_notification_icon()
    copy_launcher_icon()
    copy_action_icons()
    patch_manifest()
    patch_main_activity()
    patch_styles()
    write_keep_xml()
    patch_gradle_release()
    return 0


if __name__ == "__main__":
    sys.exit(main())
