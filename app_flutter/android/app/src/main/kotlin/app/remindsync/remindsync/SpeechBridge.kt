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
 * ## 为什么要把错误码翻译成名字
 *
 * 只回一个「识别失败」等于什么都没说：`ERROR_NO_MATCH`（没听清）和
 * `ERROR_NETWORK`（连不上语音服务）是完全不同的两回事，用户要做的下一步
 * 也不同。所以这里回**名字**（`ERROR_NETWORK` 这种），Dart 侧照着翻译成人话。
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

    /** 本机识别器失败后换系统识别器重试过一次没有。 */
    private var retriedWithSystem = false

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
                    // 等权限结果：这时候「已经开始了」还说不准，Dart 侧先当
                    // 「正在等权限」处理（见 onPermissionResult）。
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
        if (activity == null) return
        main.post {
            val ctx = activity ?: return@post
            try {
                // **不再用 isRecognitionAvailable 提前否决。**
                //
                // 有些国产 ROM 上这个查询会返回 false（语音服务是厂商助手自带的，
                // 注册方式不是标准 RecognitionService，或者查询被系统限制），
                // 但 createSpeechRecognizer 实际建得起来、也真的能识别。以前先查
                // 一次等于把这批机型一刀切掉了，用户看到的就是「没有可用的语音
                // 识别服务」——明明能用。
                //
                // 现在直接建：建不出来才算没有；建出来了就交给系统去识别，
                // 真失败时 onError 会把原因报上来。
                destroyRecognizer()
                retriedWithSystem = false
                val created = createRecognizer(ctx)
                if (created == null) {
                    push("error", code = "unavailable")
                    return@post
                }
                recognizer = created
                created.setRecognitionListener(listener)
                created.startListening(buildIntent())
            } catch (error: Exception) {
                // 建不起来 / 立刻抛异常：这台设备确实没有可用的识别服务。
                push("error", code = "unavailable")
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

    /** 识别请求。本机识别明确要求离线，别偷偷走网络。 */
    private fun buildIntent(): Intent =
        Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, languageTag)
            if (onDevice) {
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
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

    /**
     * 识别回调。
     *
     * 类型必须**显式写出来**：`onError` 里要用到 `listener` 自己（换识别器
     * 重试时要把它挂到新的识别器上），不写类型的话 Kotlin 会陷入
     * 「推断自己的类型又要先推断自己」的死循环，编译直接报
     * "Type checking has run into a recursive problem"。
     */
    private val listener: RecognitionListener = object : RecognitionListener {
        override fun onReadyForSpeech(params: Bundle?) {
            push("ready", text = if (onDevice) "onDevice" else "system")
        }

        override fun onBeginningOfSpeech() = Unit

        override fun onRmsChanged(rmsdB: Float) = Unit

        override fun onBufferReceived(buffer: ByteArray?) = Unit

        override fun onEndOfSpeech() = Unit

        override fun onError(error: Int) {
            val name = errorName(error)
            // 本机识别器多半是这台设备没下中文语言包。换系统识别器再试一次，
            // 往往就通了——比直接告诉用户「失败」有用得多。
            if (onDevice && !retriedWithSystem && isRetryable(error)) {
                retriedWithSystem = true
                onDevice = false
                main.post {
                    runCatching {
                        destroyRecognizer()
                        val fallback = createSpeechRecognizerSafely()
                        if (fallback == null) {
                            push("error", code = name)
                            return@post
                        }
                        recognizer = fallback
                        fallback.setRecognitionListener(listener)
                        fallback.startListening(buildIntent())
                    }.onFailure {
                        push("error", code = name)
                    }
                }
                return
            }
            // 走到这里说明已经是系统识别器（或本机重试过了）。
            // ERROR_CLIENT 在这种情形下几乎都是「系统里那个语音服务是个空壳」：
            // 它答应接活，一开口就把请求拒了。这种情况对用户来说就是「没有
            // 引擎」，报「被系统拒绝了」只会让人以为是自己点错了或者权限没给。
            if (!onDevice && error == SpeechRecognizer.ERROR_CLIENT) {
                push("error", code = "unavailable")
                return
            }
            push("error", code = name)
        }

        override fun onPartialResults(partialResults: Bundle?) {
            val text = firstResult(partialResults)
            if (!text.isNullOrBlank()) push("partial", text = text)
        }

        override fun onResults(results: Bundle?) {
            val text = firstResult(results)
            push("final", text = text ?: "")
            // 结果交出去就把识别器释放掉：麦克风立刻回到空闲，
            // 下一次进面板不会撞上「识别器忙」。
            main.post { destroyRecognizer() }
        }

        override fun onEvent(eventType: Int, params: Bundle?) = Unit
    }

    private fun createSpeechRecognizerSafely(): SpeechRecognizer? = try {
        SpeechRecognizer.createSpeechRecognizer(activity ?: return null)
    } catch (_: Exception) {
        null
    }

    /** 这些错误换一种识别器还有救，值得重试一次。 */
    private fun isRetryable(code: Int): Boolean = when (code) {
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE,
        SpeechRecognizer.ERROR_CANNOT_CHECK_SUPPORT,
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY,
        SpeechRecognizer.ERROR_CLIENT,
        -> true
        else -> false
    }

    /** 系统的错误码 → 一个能看懂的名字。Dart 侧照着这个名字翻译成人话。 */
    private fun errorName(code: Int): String = when (code) {
        SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "ERROR_NETWORK_TIMEOUT"
        SpeechRecognizer.ERROR_NETWORK -> "ERROR_NETWORK"
        SpeechRecognizer.ERROR_AUDIO -> "ERROR_AUDIO"
        SpeechRecognizer.ERROR_SERVER -> "ERROR_SERVER"
        SpeechRecognizer.ERROR_CLIENT -> "ERROR_CLIENT"
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "ERROR_SPEECH_TIMEOUT"
        SpeechRecognizer.ERROR_NO_MATCH -> "ERROR_NO_MATCH"
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "ERROR_RECOGNIZER_BUSY"
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "ERROR_INSUFFICIENT_PERMISSIONS"
        SpeechRecognizer.ERROR_TOO_MANY_REQUESTS -> "ERROR_TOO_MANY_REQUESTS"
        SpeechRecognizer.ERROR_SERVER_DISCONNECTED -> "ERROR_SERVER_DISCONNECTED"
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> "ERROR_LANGUAGE_NOT_SUPPORTED"
        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "ERROR_LANGUAGE_UNAVAILABLE"
        SpeechRecognizer.ERROR_CANNOT_CHECK_SUPPORT -> "ERROR_CANNOT_CHECK_SUPPORT"
        SpeechRecognizer.ERROR_CANNOT_LISTEN_TO_DOWNLOAD_EVENTS ->
            "ERROR_CANNOT_LISTEN_TO_DOWNLOAD_EVENTS"
        else -> "ERROR_$code"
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
