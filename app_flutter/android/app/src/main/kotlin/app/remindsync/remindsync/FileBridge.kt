package app.remindsync.remindsync

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

/**
 * 选一个文件（AI 智能录入用）。
 *
 * 走系统的 `ACTION_OPEN_DOCUMENT`：用户从「文件 / 相册 / 下载」里挑一个，
 * 应用拿到的是内容 URI，**不需要任何存储权限**——这是 SAF 的好处。
 *
 * 为什么要自己写而不是装插件：这个仓库的依赖越少越好，装一个插件就多一份
 * 第三方代码、一份权限声明；而这件事本身只是「发一个 Intent、读一段字节」。
 *
 * 读回来的是**字节**而不是路径：别的应用的私有目录拿不到路径，而且
 * 「读成字节」对 AI 来说才是真正要的东西。
 */
object FileBridge {

    /** 与 Dart 侧 `FileBridge.channel` 逐字一致。 */
    const val CHANNEL = "app.remindsync/file"

    private const val PICK_REQUEST_CODE = 8802
    private const val SAVE_REQUEST_CODE = 8803

    /** 单个文件的上限。太大既慢又没意义（AI 看的是内容，不是体积）。 */
    private const val MAX_BYTES = 12 * 1024 * 1024

    private var channel: MethodChannel? = null
    private var activity: Activity? = null

    /**
     * 还没回来的那次请求。
     *
     * `MethodChannel.Result` 可以**异步**再回：调用之后 Dart 那边就在等，
     * 等用户选完（或取消）才拿到结果。这是 Activity 结果的标准做法。
     */
    private var pending: MethodChannel.Result? = null
    private var savePending: MethodChannel.Result? = null
    private var saveText: String? = null

    fun attach(activity: Activity, messenger: BinaryMessenger) {
        this.activity = activity
        val ch = MethodChannel(messenger, CHANNEL)
        ch.setMethodCallHandler { call, result -> handle(call, result) }
        channel = ch
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        pending = null
        savePending = null
        saveText = null
        activity = null
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "save" -> {
                if (savePending != null) {
                    result.success(false)
                    return
                }
                val current = activity
                if (current == null) {
                    result.success(false)
                    return
                }
                val name = call.argument<String>("name") ?: "RemindSync.ics"
                val mime = call.argument<String>("mime") ?: "text/calendar"
                val text = call.argument<String>("text") ?: ""
                savePending = result
                saveText = text
                launchSave(current, name, mime)
            }
            "pick" -> {
                // 已经在选中了就不开第二个选择器：后一次请求直接回「没选」。
                if (pending != null) {
                    result.success(null)
                    return
                }
                val current = activity
                if (current == null) {
                    result.success(null)
                    return
                }
                pending = result
                launchPicker(current)
            }

            else -> result.notImplemented()
        }
    }

    /** 打开系统选择器。 */
    private fun launchPicker(current: Activity) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            // 图片、文本、PDF 都可能出现；具体能不能用由 Dart 侧判断。
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf(
                    "image/*",
                    "text/*",
                    "text/calendar",
                    "application/ics",
                    "application/pdf",
                    "application/octet-stream",
                ),
            )
        }
        try {
            current.startActivityForResult(intent, PICK_REQUEST_CODE)
        } catch (_: Exception) {
            // 没有能处理这个 Intent 的应用（极少见的定制 ROM）。
            pending?.success(null)
            pending = null
        }
    }

    /** 打开系统的「另存为」选择器。 */
    private fun launchSave(current: Activity, name: String, mime: String) {
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
            putExtra(Intent.EXTRA_TITLE, name)
        }
        try {
            current.startActivityForResult(intent, SAVE_REQUEST_CODE)
        } catch (_: Exception) {
            savePending?.success(false)
            savePending = null
            saveText = null
        }
    }

    /** 选择结果。由 `MainActivity.onActivityResult` 转过来。 */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == SAVE_REQUEST_CODE) {
            val result = savePending
            savePending = null
            val text = saveText
            saveText = null
            val uri: Uri? = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || text == null) {
                result?.success(false)
                return true
            }
            val ok = try {
                val output = activity?.contentResolver?.openOutputStream(uri)
                if (output == null) {
                    false
                } else {
                    output.use {
                        it.write(text.toByteArray(Charsets.UTF_8))
                        it.flush()
                    }
                    true
                }
            } catch (_: Exception) {
                false
            }
            result?.success(ok)
            return true
        }
        if (requestCode != PICK_REQUEST_CODE) return false
        val result = pending
        pending = null
        val uri: Uri? = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result?.success(null)
            return true
        }
        result?.success(readUri(uri))
        return true
    }

    /** 读成一个 map：名字、类型、字节（Base64）。 */
    private fun readUri(uri: Uri): Map<String, Any?>? {
        val resolver = activity?.contentResolver ?: return null
        return try {
            val mime = resolver.getType(uri) ?: "application/octet-stream"
            val bytes = resolver.openInputStream(uri)?.use { input ->
                val buffer = ByteArrayOutputStream()
                val chunk = ByteArray(16 * 1024)
                var total = 0
                while (true) {
                    val read = input.read(chunk)
                    if (read <= 0) break
                    total += read
                    if (total > MAX_BYTES) return null
                    buffer.write(chunk, 0, read)
                }
                buffer.toByteArray()
            } ?: return null
            mapOf(
                "name" to displayName(resolver, uri),
                "mime" to mime,
                "bytes" to android.util.Base64.encodeToString(
                    bytes,
                    android.util.Base64.NO_WRAP,
                ),
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun displayName(resolver: ContentResolver, uri: Uri): String {
        var cursor: Cursor? = null
        try {
            cursor = resolver.query(uri, null, null, null, null)
            if (cursor != null && cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0) {
                    val name = cursor.getString(index)
                    if (!name.isNullOrBlank()) return name
                }
            }
        } catch (_: Exception) {
            // 读不到就用默认名。
        } finally {
            cursor?.close()
        }
        return "file"
    }
}
