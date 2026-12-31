package cn.moetune.music

import android.os.IBinder
import android.os.Parcel
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 车机音源桥（FCE 车机专用，逻辑按 v1380 车机版原样移植）。
 *
 * 提供 `cn.moetune.music/source` 通道：
 * - probe      → 读 fce_misc_service_source_msg 的当前音源 / 真实音源 / 主机状态
 * - activate   → 向 fce_misc_service_source_ctrl 请求把音源切到本 App（source = "app"）
 * - deactivate → 释放本 App 音源
 * 非 FCE 车机上两个 service 均为 null，probe 返回 ctrlNull/msgNull=true，activate 返回 ok=false。
 */
object SourceBridge {
    private const val TAG = "SourceBridge"
    private const val CHANNEL = "cn.moetune.music/source"
    private const val CTRL_NAME = "fce_misc_service_source_ctrl"
    private const val MSG_NAME = "fce_misc_service_source_msg"
    private const val CTRL_DESCRIPTOR = "com.fce.misc.proxy.source.ISourceCtrl"
    private const val MSG_DESCRIPTOR = "com.fce.misc.proxy.source.ISourceMsg"
    private const val CTRL_REQUEST = 1
    private const val CTRL_RELEASE = 2
    private const val MSG_CURRENT = 1
    private const val MSG_REAL = 2
    private const val MSG_HOST_STATE = 3
    private const val APP_SOURCE = "app"

    private var channel: MethodChannel? = null
    private var ctrl: IBinder? = null
    private var msg: IBinder? = null

    fun attach(engine: FlutterEngine) {
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "probe" -> result.success(probe())
                "activate" -> result.success(transact(CTRL_REQUEST, APP_SOURCE, true))
                "deactivate" -> result.success(transact(CTRL_RELEASE, APP_SOURCE, true))
                else -> result.notImplemented()
            }
        }
        Log.e(TAG, "boot probe=${probe()}")
    }

    private fun service(name: String): IBinder? {
        return try {
            Class.forName("android.os.ServiceManager")
                .getMethod("getService", String::class.java)
                .invoke(null, name) as? IBinder
        } catch (t: Throwable) {
            Log.e(TAG, "getService $name failed", t)
            null
        }
    }

    private fun probe(): Map<String, Any?> {
        val out = LinkedHashMap<String, Any?>()
        ctrl = service(CTRL_NAME)
        msg = service(MSG_NAME)
        out["ctrlNull"] = ctrl == null
        out["msgNull"] = msg == null
        val m = msg
        if (m != null) {
            out["currentSource"] = readString(m, MSG_CURRENT)
            out["realSource"] = readString(m, MSG_REAL)
            out["hostState"] = readInt(m, MSG_HOST_STATE)
        }
        Log.e(TAG, "probe=$out")
        return out
    }

    private fun transact(code: Int, source: String, showUi: Boolean): Map<String, Any?> {
        val out = LinkedHashMap<String, Any?>()
        val binder = ctrl
        if (binder == null) {
            out["ok"] = false
            out["reason"] = "ctrl binder null"
            return out
        }
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        try {
            data.writeInterfaceToken(CTRL_DESCRIPTOR)
            data.writeString(source)
            data.writeInt(if (showUi) 1 else 0)
            binder.transact(code, data, reply, 0)
            reply.readException()
            out["ok"] = reply.readInt() != 0
            out["source"] = source
            Log.e(TAG, "transact code=$code source=$source -> ok=${out["ok"]}")
        } catch (t: Throwable) {
            out["ok"] = false
            out["error"] = t.javaClass.simpleName
            out["errorMessage"] = t.message
            Log.e(TAG, "transact code=$code failed", t)
        } finally {
            data.recycle()
            reply.recycle()
        }
        return out
    }

    private fun readString(b: IBinder, code: Int): String? {
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        return try {
            data.writeInterfaceToken(MSG_DESCRIPTOR)
            b.transact(code, data, reply, 0)
            reply.readException()
            reply.readString()
        } catch (t: Throwable) {
            Log.e(TAG, "readString code=$code failed", t)
            null
        } finally {
            data.recycle()
            reply.recycle()
        }
    }

    private fun readInt(b: IBinder, code: Int): Int? {
        val data = Parcel.obtain()
        val reply = Parcel.obtain()
        return try {
            data.writeInterfaceToken(MSG_DESCRIPTOR)
            b.transact(code, data, reply, 0)
            reply.readException()
            reply.readInt()
        } catch (t: Throwable) {
            Log.e(TAG, "readInt code=$code failed", t)
            null
        } finally {
            data.recycle()
            reply.recycle()
        }
    }
}
