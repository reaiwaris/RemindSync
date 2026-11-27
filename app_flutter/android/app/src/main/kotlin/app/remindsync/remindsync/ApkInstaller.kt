package app.remindsync.remindsync

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File

/**
 * 应用内更新：给 Dart 一个可写的 APK 路径，并把下载好的 APK 交给系统安装器。
 *
 * 三件事：
 *
 *  1. 落盘位置：`getExternalFilesDir(null)`（应用外部私有目录，其它应用读不到，
 *     卸载时系统一并清掉）；个别机器上拿不到外部目录时退回 `cacheDir`。
 *  2. FileProvider：把 `file://` 换成 `content://`，再用 ACTION_VIEW 打开安装器。
 *     Android 7+ 直接传 `file://` 会触发 `FileUriExposedException`。
 *  3. Android 8+ 的「安装未知应用」：先查 `canRequestPackageInstalls()`，没允许
 *     就跳 `ACTION_MANAGE_UNKNOWN_APP_SOURCES`，并告诉 Dart 回来后再试一次。
 *
 * 所有失败都折成一个字符串返回，不抛异常——安装失败不能把设置页弄崩。
 */
object ApkInstaller {

    /** 与 Dart 侧 `ApkBridge.channel` 逐字一致。 */
    const val CHANNEL = "app.remindsync/apk"

    private const val APK_MIME = "application/vnd.android.package-archive"

    /** 返回下载用的绝对路径；文件名做一次白名单清洗，避免路径穿越。 */
    fun downloadPath(context: Context, fileName: String): String {
        val dir = context.getExternalFilesDir(null) ?: context.cacheDir
        if (!dir.exists()) dir.mkdirs()
        val safeName = fileName.replace(Regex("[^A-Za-z0-9._-]"), "_")
        val finalName =
            if (safeName.lowercase().endsWith(".apk")) safeName else "$safeName.apk"
        val target = File(dir, finalName)
        // 以前下载过的那些没用了：装完不删，每更新一版就多留一个 60MB 多的包。
        // 连着更新几十版，「应用占用空间」轻松上 GB（真出过 3GB）。
        cleanupOldApks(context, keepPath = target.absolutePath)
        return target.absolutePath
    }

    /**
     * 清掉以前下载过的安装包。
     *
     * @param keepPath 这一份要留着（正打算装它）。
     * @param onlyOlderToInstalled 为 true 时只删「版本号 ≤ 已装版本」的那些：
     *   启动时用这个——已经装过的版本是多余的，但用户刚下载、还没点安装的
     *   那一份得留着，否则系统安装界面会拿到一个不存在的文件。
     */
    fun cleanupOldApks(
        context: Context,
        keepPath: String? = null,
        onlyOlderToInstalled: Boolean = false,
    ) {
        val installed = if (onlyOlderToInstalled) installedVersion(context) else null
        val dirs = listOfNotNull(context.getExternalFilesDir(null), context.cacheDir)
        for (dir in dirs) {
            val files = dir.listFiles { f ->
                f.isFile && f.name.endsWith(".apk", ignoreCase = true)
            } ?: continue
            for (file in files) {
                if (keepPath != null && file.absolutePath == keepPath) continue
                if (installed != null) {
                    val version = versionOf(file.name)
                    // 版本号认不出来就别乱删：万一是别的版本，留着。
                    if (version == null) continue
                    if (compareVersions(version, installed) > 0) continue
                }
                runCatching { file.delete() }
            }
        }
    }

    /** 已装版本（versionName）拆成数字段：`1.86.37` → `[1, 86, 37]`。 */
    private fun installedVersion(context: Context): IntArray? = try {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        versionOf("RemindSync-${info.versionName}.apk")
    } catch (_: Exception) {
        null
    }

    /** 从文件名里取出版本号：`RemindSync-1.86.37.apk` → `[1, 86, 37]`。 */
    private fun versionOf(fileName: String): IntArray? {
        var base = fileName
        if (base.endsWith(".apk", ignoreCase = true)) base = base.dropLast(4)
        if (base.startsWith("RemindSync-")) base = base.removePrefix("RemindSync-")
        val parts = base.split('.').mapNotNull { it.toIntOrNull() }
        if (parts.isEmpty()) return null
        return parts.toIntArray()
    }

    /** 逐段比大小：`1.86.9` 比 `1.86.37` 小，不能按字符串比。 */
    private fun compareVersions(a: IntArray, b: IntArray): Int {
        val size = maxOf(a.size, b.size)
        for (index in 0 until size) {
            val left = if (index < a.size) a[index] else 0
            val right = if (index < b.size) b[index] else 0
            if (left != right) return left - right
        }
        return 0
    }

    /**
     * 拉起系统安装器。
     *
     * @return `opened`：安装界面已打开；`needs_permission`：已跳到「安装未知应用」
     *   设置页，Dart 侧等用户回来再调一次；其余（`invalid` / `no_activity` /
     *   `failed`）表示这次装不了，界面退回到「打开下载页」。
     */
    fun install(context: Context, path: String): String {
        val file = File(path)
        if (!file.exists() || !file.isFile || file.length() <= 0L) return "invalid"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !context.packageManager.canRequestPackageInstalls()
        ) {
            return if (openUnknownSourcesSettings(context)) {
                "needs_permission"
            } else {
                "failed"
            }
        }
        return launchInstaller(context, file)
    }

    private fun launchInstaller(context: Context, file: File): String {
        return try {
            val uri = FileProvider.getUriForFile(
                context,
                "${context.packageName}.fileprovider",
                file,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, APK_MIME)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                // 用 applicationContext 调时也需要 NEW_TASK；用 Activity 调不冲突。
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                // 个别 ROM 只认 ClipData 里的授权，光有 flag 会被安装器拒绝。
                clipData = android.content.ClipData.newRawUri("", uri)
            }
            // 不用 resolveActivity 先做判断：Android 11+ 的包可见性会让它返回 null，
            // 明明能装的机器会被误判成「没有安装器」。直接 startActivity，按异常收口。
            context.startActivity(intent)
            "opened"
        } catch (_: ActivityNotFoundException) {
            "no_activity"
        } catch (_: Exception) {
            "failed"
        }
    }

    /** 跳「安装未知应用」页；个别 ROM 没有这一页时退回应用详情页。 */
    private fun openUnknownSourcesSettings(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val packageUri = Uri.parse("package:${context.packageName}")
        val candidates = listOf(
            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, packageUri),
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri),
        )
        for (intent in candidates) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
                // 这个 ROM 没有这一页，试下一个。
            } catch (_: Exception) {
                // 试下一个。
            }
        }
        return false
    }
}
