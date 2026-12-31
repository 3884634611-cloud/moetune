package cn.moetune.music

import android.os.Binder
import android.os.Handler
import android.os.IBinder
import android.os.IInterface
import android.os.Looper
import android.os.Parcel
import android.util.Log
import android.view.KeyEvent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 车机方控桥（FCE 车机专用，逻辑按 v1380 车机版原样移植）。
 *
 * 车机系统服务 `fce_misc_service_input` 提供方向盘按键回调，这里注册一个监听 Binder，
 * 收到按键后通过 `cn.moetune.music/wheel` 的 `onKey` 事件发给 Dart（keyCode/action/target）。
 * 非 FCE 车机或手机上 getService 返回 null，只会发一条 probe 日志，不影响使用。
 */
object WheelBridge {
    private const val TAG = "WheelBridge"
    private const val CHANNEL = "cn.moetune.music/wheel"
    private const val SERVICE_NAME = "fce_misc_service_input"
    private const val INPUT_DESCRIPTOR = "com.fce.misc.proxy.input.IMiscInput"
    private const val LISTENER_DESCRIPTOR = "com.fce.misc.proxy.input.IMiscInputListener"
    private const val TRANSACT_REGISTER = 1
    private const val TRANSACT_ON_KEY_EVENT = 2
    private const val TRANSACT_INTERFACE = 1598968902

    private var channel: MethodChannel? = null
    private var remote: IBinder? = null
    private var callback: IBinder? = null
    private val main = Handler(Looper.getMainLooper())

    fun attach(engine: FlutterEngine) {
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            Log.e(TAG, "dart ack: ${call.method} ${call.arguments}")
            result.success(null)
        }
        probe()
    }

    private fun probe() {
        val out = LinkedHashMap<String, Any?>()
        try {
            val binder = Class.forName("android.os.ServiceManager")
                .getMethod("getService", String::class.java)
                .invoke(null, SERVICE_NAME) as? IBinder
            remote = binder
            out["binderNull"] = binder == null
            if (binder == null) {
                out["stage"] = "binder"
                out["ok"] = false
                out["reason"] = "ServiceManager.getService returned null"
                emit("probe", out)
                Log.e(TAG, "probe: binder null")
                return
            }
            val listener = ListenerBinder()
            callback = listener
            val data = Parcel.obtain()
            try {
                data.writeInterfaceToken(INPUT_DESCRIPTOR)
                data.writeStrongBinder(listener)
                binder.transact(TRANSACT_REGISTER, data, null, 1)
                out["stage"] = "register"
                out["ok"] = true
                out["transactOk"] = true
                Log.e(TAG, "probe: registerListener transact ok")
            } catch (t: Throwable) {
                out["stage"] = "register"
                out["ok"] = false
                out["error"] = t.javaClass.simpleName
                out["errorMessage"] = t.message
                Log.e(TAG, "probe: register failed", t)
            } finally {
                data.recycle()
            }
            emit("probe", out)
        } catch (t: Throwable) {
            out["stage"] = "reflect"
            out["ok"] = false
            out["error"] = t.javaClass.simpleName
            out["errorMessage"] = t.message
            emit("probe", out)
            Log.e(TAG, "probe: reflect failed", t)
        }
    }

    private fun emit(method: String, args: Map<String, Any?>) {
        main.post {
            try {
                channel?.invokeMethod(method, args, object : MethodChannel.Result {
                    override fun success(result: Any?) {}
                    override fun error(code: String, msg: String?, details: Any?) {
                        Log.e(TAG, "channel error: $code $msg detail=$details")
                    }

                    override fun notImplemented() {
                        Log.e(TAG, "channel notImplemented: no Dart handler for $method")
                    }
                })
            } catch (t: Throwable) {
                Log.e(TAG, "emit fail", t)
            }
        }
    }

    private class ListenerBinder : Binder(), IInterface {
        override fun asBinder(): IBinder = this

        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            if (code == TRANSACT_INTERFACE) {
                reply?.writeString(LISTENER_DESCRIPTOR)
                return true
            }
            if (code != TRANSACT_ON_KEY_EVENT) {
                return super.onTransact(code, data, reply, flags)
            }
            data.enforceInterface(LISTENER_DESCRIPTOR)
            val event = if (data.readInt() != 0) KeyEvent.CREATOR.createFromParcel(data) else null
            val target = data.readInt()
            val keyCode = event?.keyCode ?: -1
            val action = event?.action ?: -1
            Log.e(TAG, "onKeyEvent keyCode=$keyCode action=$action target=$target")
            WheelBridge.emit(
                "onKey",
                mapOf("keyCode" to keyCode, "action" to action, "target" to target)
            )
            return true
        }
    }
}
