package app.remindsync.remindsync

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 语音识别：系统自带的 `android.speech.SpeechRecognizer`，不装第三方插件。
 *
 * ## 为什么优先用「本机识别」
 *
 * Android 12（API 31）起可以建**离线识别器**（`createOnDeviceSpeechRecognizer`）：
 * 音频不出设备，不经过任何服务器。设备没下对应的语言模型时它会抛异常或
 * 根本建不起来，这时才退回普通识别器——那一条**可能**走系统云端。
 *
 * 所以原生侧会把「这次是不是本机识别」告诉 Dart，界面照实写出来，
 * 不含糊成「完全离线」。
 *
 * ## 事件怎么送回 Dart
 *
 * 识别过程中原生**反过来调用**同一个通道：`partial` / `final` / `error` /
 * `ready` / `permissionDenied`。Dart 侧在 `SpeechBridge.listen()` 里挂监听。
 */
object SpeechBridge {

    /** 与 Dart 侧 `SpeechBridge.channel` 逐字一致。 */
    const val CHANNEL = "app.remindsync/speech"

    private const val PERMISSION_REQUEST_CODE = 8801

    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var recognizer: SpeechRecognizer? = null

    /** 权限申请弹窗已经弹出来、结果还没回来时，先记着「要开始识别」。 */
    private var pendingStart = false

    /** 这次是不是本机（离线）识别。 */
    private var onDevice = false

    private var languageTag = "zh-CN"

    private val main = Handler(Looper.getMainLooper())

    /** 挂到引擎上。[messenger] 一般是 `flutterEngine.dartExecutor.binaryMessenger`。 */
    fun attach(activity: Activity, messenger: BinaryMessenger) {
        this.activity = activity
        val ch = MethodChannel(messenger, CHANNEL)
        ch.setMethodCallHandler { call, result -> handle(call, result) }
        channel = ch
    }

    /** 页面/引擎销毁时收摊：释放识别器，避免它继续持有麦克风。 */
    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        destroyRecognizer()
        activity = null
        pendingStart = false
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val ctx = activity
        when (call.method) {
            "isAvailable" -> {
                result.success(ctx != null && SpeechRecognizer.isRecognitionAvailable(ctx))
            }

            "hasPermission" -> {
                result.success(ctx != null && hasRecordPermission(ctx))
            }

            "requestPermission" -> {
                val current = ctx
                if (current == null) {
                    result.success(false)
                    return
                }
                if (hasRecordPermission(current)) {
                    result.success(true)
                    return
                }
                ActivityCompat.requestPermissions(
                    current,
                    arrayOf(Manifest.permission.RECORD_AUDIO),
                    PERMISSION_REQUEST_CODE,
                )
                // 结果要等 onRequestPermissionsResult 回调，这里先给 false。
                result.success(false)
            }

            "start" -> {
                val current = ctx
                if (current == null) {
                    result.success(false)
                    return
                }
                val language = call.argument<String>("language")
                if (!language.isNullOrBlank()) languageTag = language
                if (!hasRecordPermission(current)) {
                    pendingStart = true
                    ActivityCompat.requestPermissions(
                        current,
                        arrayOf(Manifest.permission.RECORD_AUDIO),
                        PERMISSION_REQUEST_CODE,
                    )
                    result.success(false)
                    return
                }
                startListening()
                result.success(true)
            }

            "stop" -> {
                // stopListening 会触发 onResults，把已经听到的内容交出去。
                // 方法名不是 stop()——系统里叫 stopListening。
                runCatching { recognizer?.stopListening() }
                result.success(null)
            }

            "cancel" -> {
                pendingStart = false
                runCatching { recognizer?.cancel() }
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    /** 权限弹窗的结果。由 `MainActivity.onRequestPermissionsResult` 转过来。 */
    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != PERMISSION_REQUEST_CODE) return
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        val wantsStart = pendingStart
        pendingStart = false
        if (granted) {
            if (wantsStart) startListening()
        } else {
            push("permissionDenied")
        }
    }

    private fun hasRecordPermission(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    /** 开始识别。识别器必须在主线程上创建。 */
    private fun startListening() {
        val ctx = activity ?: return
        main.post {
            try {
                destroyRecognizer()
                val created = createRecognizer(ctx)
                if (created == null) {
                    push("error", code = "unavailable")
                    return@post
                }
                recognizer = created
                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(
                        RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                        RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
                    )
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, languageTag)
                    if (onDevice) {
                        // 本机识别就明确要求离线，别偷偷走网络。
                        putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                    }
                }
                created.setRecognitionListener(listener)
                created.startListening(intent)
            } catch (error: Exception) {
                push("error", code = error.javaClass.simpleName)
            }
        }
    }

    /**
     * 建识别器：优先本机（离线），不行再退回系统默认。
     *
     * `createOnDeviceSpeechRecognizer` 在没有对应语言模型时会抛异常，
     * 所以这里整段都包起来。
     */
    private fun createRecognizer(context: Context): SpeechRecognizer? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                if (SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) {
                    onDevice = true
                    return SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
                }
            } catch (_: Exception) {
                // 没有本机模型，继续往下走。
            }
        }
        onDevice = false
        return try {
            SpeechRecognizer.createSpeechRecognizer(context)
        } catch (_: Exception) {
            null
        }
    }

    private fun destroyRecognizer() {
        val current = recognizer
        recognizer = null
        if (current == null) return
        runCatching {
            current.setRecognitionListener(null)
            current.destroy()
        }
    }

    private val listener = object : RecognitionListener {
        override fun onReadyForSpeech(params: Bundle?) {
            push("ready", text = if (onDevice) "onDevice" else "system")
        }

        override fun onBeginningOfSpeech() = Unit

        override fun onRmsChanged(rmsdB: Float) = Unit

        override fun onBufferReceived(buffer: ByteArray?) = Unit

        override fun onEndOfSpeech() = Unit

        override fun onError(error: Int) {
            push("error", code = error.toString())
        }

        override fun onPartialResults(partialResults: Bundle?) {
            val text = firstResult(partialResults)
            if (!text.isNullOrBlank()) push("partial", text = text)
        }

        override fun onResults(results: Bundle?) {
            val text = firstResult(results)
            push("final", text = text ?: "")
        }

        override fun onEvent(eventType: Int, params: Bundle?) = Unit
    }

    private fun firstResult(bundle: Bundle?): String? {
        val list = bundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
        return if (list.isNullOrEmpty()) null else list.firstOrNull()
    }

    /** 把事件推给 Dart。通道调用必须回主线程。 */
    private fun push(type: String, text: String = "", code: String = "") {
        val target = channel ?: return
        val payload = mapOf("text" to text, "code" to code)
        main.post {
            runCatching { target.invokeMethod(type, payload) }
        }
    }
}
