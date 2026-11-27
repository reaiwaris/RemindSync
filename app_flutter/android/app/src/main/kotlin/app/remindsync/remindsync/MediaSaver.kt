package app.remindsync.remindsync

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import java.io.File

/**
 * 把应用里的图片存到手机上。
 *
 * 许可证卡片上带着购买二维码，用户看清了还想存下来——这一份要落到系统的
 * 相册里，才在别的应用里也找得到（截图、聊天里发出去都方便）。
 *
 * 两条路：
 *
 *  * Android 10（API 29）起走 MediaStore：写进「图片/RemindSync」目录，
 *    **不需要任何权限**（分区存储下应用自己写的文件不需要授权）；
 *  * 更早的版本写不进公共目录（要 WRITE_EXTERNAL_STORAGE 运行时授权，
 *    麻烦且用户未必给），于是存到应用自己的外部目录，再用 FileProvider
 *    拉起系统的看图程序，用户从那儿另存。
 */
object MediaSaver {

    /** 与 Dart 侧 `MediaBridge.channel` 逐字一致。 */
    const val CHANNEL = "app.remindsync/media"

    private const val PNG_MIME = "image/png"

    /**
     * 把 Flutter 资产里的图片存到手机。
     *
     * @param assetPath 相对于 `assets/` 的路径，例如
     *   `assets/images/license-qr-light.png`。
     * @param displayName 存下来时的文件名。
     * @return `saved`（已进相册）/ `opened`（已存到应用目录并拉起看图程序）/
     *   `failed`。
     */
    fun saveAssetImage(context: Context, assetPath: String, displayName: String): String {
        return try {
            val bytes = readAsset(context, assetPath) ?: return "failed"
            saveBytes(context, bytes, displayName)
        } catch (_: Exception) {
            "failed"
        }
    }

    /**
     * 存一段已经渲染好的位图。
     *
     * 许可证卡片是用代码画出来的，磁盘上没有对应的图片文件：用户在应用里点
     * 「下载图片」时先把卡片渲染成 PNG，再走这条路存进相册。
     *
     * @return `saved`（已进相册）/ `opened`（已存到应用目录并拉起看图程序）/
     *   `failed`。
     */
    fun saveBytes(context: Context, bytes: ByteArray, displayName: String): String {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                if (saveToMediaStore(context, bytes, displayName)) "saved" else "failed"
            } else {
                saveToAppDir(context, bytes, displayName)
            }
        } catch (_: Exception) {
            "failed"
        }
    }

    /** 读 Flutter 打包进来的资产。 */
    private fun readAsset(context: Context, assetPath: String): ByteArray? = try {
        context.assets.open("flutter_assets/$assetPath").use { it.readBytes() }
    } catch (_: Exception) {
        null
    }

    /** Android 10+：直接写进系统的「图片」集合，不需要权限。 */
    private fun saveToMediaStore(
        context: Context,
        bytes: ByteArray,
        displayName: String,
    ): Boolean {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, displayName)
            put(MediaStore.Images.Media.MIME_TYPE, PNG_MIME)
            put(
                MediaStore.Images.Media.RELATIVE_PATH,
                Environment.DIRECTORY_PICTURES + File.separator + "RemindSync",
            )
            // 先挂起，写完再放出来：写一半的文件不会出现在相册里。
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: return false
        resolver.openOutputStream(uri)?.use { it.write(bytes) } ?: return false
        values.clear()
        values.put(MediaStore.Images.Media.IS_PENDING, 0)
        resolver.update(uri, values, null, null)
        return true
    }

    /** Android 9 及更早：存进应用自己的外部目录，再拉起系统看图程序。 */
    private fun saveToAppDir(context: Context, bytes: ByteArray, displayName: String): String {
        val dir = context.getExternalFilesDir(Environment.DIRECTORY_PICTURES)
            ?: context.cacheDir
        if (!dir.exists()) dir.mkdirs()
        val file = File(dir, displayName)
        file.writeBytes(bytes)
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, PNG_MIME)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            // 个别 ROM 只认 ClipData 里的授权，光有 flag 会被拒绝。
            clipData = android.content.ClipData.newRawUri("", uri)
        }
        context.startActivity(intent)
        return "opened"
    }
}
