package cn.moetune.music

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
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
