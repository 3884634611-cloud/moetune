package cn.moetune.music

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.os.Environment
import android.os.storage.StorageManager
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ensureMediaChannel()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 车机壳层（v1380 车机版同款）：方控按键 / 音源抢占 / 返回车机桌面。
        // 手机上没有 FCE 服务，bridge 只做一次探针、无副作用；Dart 端仅车机版注册这些通道。
        WheelBridge.attach(flutterEngine)
        SourceBridge.attach(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cn.moetune.music/nav")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "backToDesktop" -> {
                        runOnUiThread {
                            moveTaskToBack(true)
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // 横屏播放页常亮：仅在该页面横屏期间加 FLAG_KEEP_SCREEN_ON。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cn.moetune.music/screen")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "keepAwake" -> {
                        val on = call.arguments as? Boolean ?: false
                        runOnUiThread {
                            if (on) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                        }
                        result.success(null)
                    }
                    "installApk" -> {
                        // 更新包已下载到 cache，交给系统安装器；Android 8+ 需用户允许"安装未知应用"。
                        val path = call.arguments as? String
                        if (path == null) {
                            result.error("bad_args", "path is null", null)
                        } else {
                            runOnUiThread {
                                try {
                                    // Android 8+ 必须由用户给本应用「安装未知应用」权限，
                                    // 否则 startActivity 会被系统静默拒绝。
                                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                        !packageManager.canRequestPackageInstalls()
                                    ) {
                                        val settings = Intent(
                                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                            Uri.parse("package:$packageName")
                                        ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                                        startActivity(settings)
                                        result.error("need_permission", "请先允许安装未知应用", null)
                                        return@runOnUiThread
                                    }
                                    val uri = FileProvider.getUriForFile(
                                        this, "$packageName.fileprovider", File(path)
                                    )
                                    val intent = Intent(Intent.ACTION_VIEW).apply {
                                        setDataAndType(uri, "application/vnd.android.package-archive")
                                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    startActivity(intent)
                                    result.success(true)
                                } catch (e: Exception) {
                                    result.error("install_failed", e.message, null)
                                }
                            }
                        }
                    }
                    "openUrl" -> {
                        val url = call.arguments as? String
                        if (url == null) {
                            result.error("bad_args", "url is null", null)
                        } else {
                            runOnUiThread {
                                try {
                                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                                    result.success(true)
                                } catch (e: Exception) {
                                    result.error("open_failed", e.message, null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // 后台保活：下载 / 签到的前台服务，以及电池优化白名单、自启动设置入口。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cn.moetune.music/keepalive")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start", "update" -> {
                        try {
                            val title = call.argument<String>("title") ?: "元音正在后台运行"
                            val text = call.argument<String>("text") ?: ""
                            if (call.method == "start") {
                                TaskKeepAliveService.start(this, title, text)
                            } else {
                                TaskKeepAliveService.update(this, title, text)
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("keepalive_failed", e.message, null)
                        }
                    }
                    "stop" -> {
                        try {
                            TaskKeepAliveService.stop(this)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("keepalive_failed", e.message, null)
                        }
                    }
                    "isIgnoringBatteryOptimizations" -> {
                        val pm = getSystemService(PowerManager::class.java)
                        result.success(pm?.isIgnoringBatteryOptimizations(packageName) ?: false)
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        runOnUiThread {
                            try {
                                val pm = getSystemService(PowerManager::class.java)
                                if (pm != null && pm.isIgnoringBatteryOptimizations(packageName)) {
                                    result.success(true)
                                    return@runOnUiThread
                                }
                                val direct = Intent(
                                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                    Uri.parse("package:$packageName")
                                ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                                try {
                                    startActivity(direct)
                                } catch (_: Exception) {
                                    startActivity(
                                        Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    )
                                }
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("battery_failed", e.message, null)
                            }
                        }
                    }
                    "openAutoStartSettings" -> {
                        runOnUiThread {
                            result.success(openAutoStartSettings())
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // 存储卷列表：用于下载目录选择（包含 U 盘 / SD 卡等可移除卷）。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cn.moetune.music/storage")
            .setMethodCallHandler { call, result ->
                if (call.method == "listVolumes") {
                    try {
                        result.success(listVolumes())
                    } catch (e: Exception) {
                        result.error("volumes_failed", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun listVolumes(): List<Map<String, Any>> {
        val out = ArrayList<Map<String, Any>>()
        val seen = HashSet<String>()
        try {
            val sm = getSystemService(StorageManager::class.java)
            for (v in sm.storageVolumes) {
                if (v.state != Environment.MEDIA_MOUNTED) continue
                var path: String? = null
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    path = v.directory?.absolutePath
                }
                if (path.isNullOrEmpty()) {
                    try {
                        path = v.javaClass.getMethod("getPath").invoke(v) as? String
                    } catch (_: Exception) {
                    }
                }
                if (path.isNullOrEmpty()) continue
                if (!seen.add(path)) continue
                val label = try {
                    v.getDescription(this)
                } catch (_: Exception) {
                    if (v.isPrimary) "内部存储" else if (v.isRemovable) "外接存储" else "存储"
                }
                out.add(
                    mapOf(
                        "path" to path,
                        "label" to (label.ifEmpty { if (v.isPrimary) "内部存储" else "外接存储" }),
                        "removable" to v.isRemovable,
                        "primary" to v.isPrimary,
                        "uuid" to (v.uuid ?: "")
                    )
                )
            }
        } catch (_: Exception) {
        }
        if (out.isEmpty()) {
            val root = Environment.getExternalStorageDirectory()?.absolutePath
            if (!root.isNullOrEmpty()) {
                out.add(
                    mapOf(
                        "path" to root,
                        "label" to "内部存储",
                        "removable" to false,
                        "primary" to true,
                        "uuid" to ""
                    )
                )
            }
        }
        out.sortBy { if (it["primary"] == true) 0 else 1 }
        return out
    }

    /// 打开各厂商的「自启动 / 后台运行」管理页；找不到则退到应用详情页。
    private fun openAutoStartSettings(): Boolean {
        val candidates = listOf(
            // vivo / iQOO（OriginOS）
            "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
            "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager",
            "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
            // OPPO / 一加 / 真我
            "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
            "com.oplus.safecenter" to "com.oplus.safecenter.permission.startup.StartupAppListActivity",
            "com.oppo.safe" to "com.oppo.safe.permission.startup.StartupAppListActivity",
            // 小米 / 红米
            "com.miui.securitycenter" to "com.miui.permcenter.autostart.AutoStartManagementActivity",
            // 华为 / 荣耀
            "com.huawei.systemmanager" to "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
            "com.huawei.systemmanager" to "com.huawei.systemmanager.optimize.process.ProtectActivity",
            // 三星 / 魅族
            "com.samsung.android.lool" to "com.samsung.android.sm.ui.battery.BatteryActivity",
            "com.meizu.safe" to "com.meizu.safe.security.SHOW_APPSEC"
        )
        for ((pkg, cls) in candidates) {
            try {
                val intent = Intent()
                    .setComponent(android.content.ComponentName(pkg, cls))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (intent.resolveActivity(packageManager) != null) {
                    startActivity(intent)
                    return true
                }
            } catch (_: Exception) {
            }
        }
        return try {
            startActivity(
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:$packageName")
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        } catch (_: Exception) {
            false
        }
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
        private const val CHANNEL = "cn.moetune.music.channel.audio"
    }
}
