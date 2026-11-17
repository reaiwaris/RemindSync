package app.remindsync.remindsync

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 录音：给「系统语音识别不可用」这条兜底路用。
 *
 * ## 为什么还要自己录
 *
 * `android.speech.SpeechRecognizer` 不是系统自带的引擎，它只是去问系统里有没有
 * 第三方注册的服务。国内大量机型根本没有——识别器建得起来，`startListening`
 * 却立刻回 `ERROR_CLIENT`（服务的空壳）。
 *
 * 这时唯一还能把「说话」变成文字的办法，就是自己录一段音频，送到用户
 * **自己的** AI 接口去转写（`/audio/transcriptions`）。作者仍然没有服务器，
 * 音频只从这台手机发到用户填的那个地址。
 *
 * ## 输出
 *
 * 单声道 16 kHz、AAC 编码的 m4a：语音转写模型要的就是这个规格，采样率
 * 再高只是让文件变大、上传更慢。
 *
 * 录到 cacheDir，`stop` 时读成字节、base64 回给 Dart，然后立刻删掉文件——
 * 录音不该在手机里留痕。
 */
object AudioBridge {

    /** 与 Dart 侧 `AudioRecorder.channel` 逐字一致。 */
    const val CHANNEL = "app.remindsync/audio"

    private const val PERMISSION_REQUEST_CODE = 8802

    /** 小于这个字节数基本是「按错了一下」，没有可转写的内容。 */
    private const val MIN_BYTES = 1200

    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var recorder: MediaRecorder? = null
    private var file: File? = null

    /** 权限弹窗期间用户想开始录音。 */
    private var pendingStart = false

    private val main = Handler(Looper.getMainLooper())

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        this.activity = activity
        val ch = MethodChannel(messenger, CHANNEL)
        ch.setMethodCallHandler { call, result -> handle(call, result) }
        channel = ch
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        cancel()
        activity = null
        pendingStart = false
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val ctx = activity
        when (call.method) {
            "hasPermission" -> result.success(ctx != null && hasRecordPermission(ctx))

            "start" -> {
                val current = ctx
                if (current == null) {
                    result.success(false)
                    return
                }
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
                result.success(startRecording(current))
            }

            "stop" -> {
                // stop 要走主线程：MediaRecorder 的收尾必须在创建它的线程上。
                main.post {
                    val payload = stopRecording()
                    result.success(payload)
                }
            }

            "cancel" -> {
                cancel()
                result.success(true)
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
        if (!granted) return
        if (!wantsStart) return
        val ctx = activity ?: return
        startRecording(ctx)
    }

    private fun hasRecordPermission(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun startRecording(context: Context): Boolean {
        if (recorder != null) return true
        var created: MediaRecorder? = null
        var out: File? = null
        return try {
            out = File(context.cacheDir, "voice_${System.currentTimeMillis()}.m4a")
            created = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(context)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            created.setAudioSource(MediaRecorder.AudioSource.VOICE_RECOGNITION)
            created.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            created.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            // 转写模型的标准输入：单声道 16 kHz。
            created.setAudioChannels(1)
            created.setAudioSamplingRate(16000)
            created.setAudioEncodingBitRate(32000)
            created.setOutputFile(out.absolutePath)
            created.prepare()
            created.start()
            recorder = created
            file = out
            true
        } catch (_: Exception) {
            runCatching { created?.release() }
            runCatching { out?.delete() }
            recorder = null
            file = null
            false
        }
    }

    /** 停止并交出音频。没有内容（太短 / 出错）时返回 null。 */
    private fun stopRecording(): Map<String, Any>? {
        val current = recorder ?: return null
        val out = file
        recorder = null
        file = null
        return try {
            current.stop()
            current.release()
            if (out == null || !out.exists()) return null
            val bytes = out.readBytes()
            out.delete()
            if (bytes.size < MIN_BYTES) return null
            mapOf(
                "base64" to Base64.encodeToString(bytes, Base64.NO_WRAP),
                "mime" to "audio/m4a",
                "size" to bytes.size,
            )
        } catch (_: Exception) {
            runCatching { current.release() }
            runCatching { out?.delete() }
            null
        }
    }

    private fun cancel() {
        val current = recorder
        val out = file
        recorder = null
        file = null
        if (current != null) {
            // 没 start 过就 stop 会抛，包起来。
            runCatching { current.stop() }
            runCatching { current.release() }
        }
        runCatching { out?.delete() }
    }
}
