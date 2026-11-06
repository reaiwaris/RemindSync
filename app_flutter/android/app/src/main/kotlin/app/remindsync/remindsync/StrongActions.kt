package app.remindsync.remindsync

import android.app.NotificationManager
import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * 锁屏强提醒页上按下的动作：**只记录，不直接改库**。
 *
 * 那一页是独立 FlutterActivity，应用可能已经被系统杀掉，Dart 侧没有数据库连接；
 * 在原生里硬写会写出另一份真相。动作先落到 [ACTION_FILE]，等应用下次启动 / 回到
 * 前台时由 `HomeShell._drainStrongActions` 取走执行（完成 / 稍后）。
 *
 * 队列文件保留上一版的格式（JSON 数组），所以升级前排在文件里的动作仍然能被读走。
 */
object StrongActions {
    /** 页面上按下的动作暂存在这里，交给 Dart 侧执行。 */
    const val ACTION_FILE = "strong_actions.json"

    const val ACTION_DONE = "done"
    const val ACTION_SNOOZE = "snooze"

    /** 读出并清空待执行的动作（Dart 侧调用）。 */
    fun popActions(context: Context): String {
        val file = context.getFileStreamPath(ACTION_FILE)
        if (!file.exists()) return "[]"
        val text = runCatching { file.readText() }.getOrDefault("[]")
        runCatching { file.delete() }
        return text
    }

    /** 记一条动作。写失败不抛：页面该关还是要关。 */
    fun append(context: Context, taskId: String, action: String, minutes: Int = 5) {
        val file = context.getFileStreamPath(ACTION_FILE)
        val array = runCatching {
            JSONArray(if (file.exists()) file.readText() else "[]")
        }.getOrElse { JSONArray() }
        array.put(
            JSONObject()
                .put("taskId", taskId)
                .put("action", action)
                .put("minutes", minutes)
                .put("at", System.currentTimeMillis()),
        )
        runCatching { file.writeText(array.toString()) }
    }

    /** 动作处理完，通知栏里那条强提醒也应该收掉。 */
    fun cancelNotification(context: Context, key: String) {
        if (key.isEmpty()) return
        runCatching {
            val manager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.cancel(StrongAlarm.notificationIdFor(key))
        }
    }
}
