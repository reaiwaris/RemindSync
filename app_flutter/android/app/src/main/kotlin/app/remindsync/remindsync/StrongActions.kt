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
 * **但「稍后」不能只靠这个队列**：锁屏场景下用户根本不会打开应用，队列没有执行者，
 * 5 分钟后自然什么都不会发生。所以点稍后的那一刻，闹钟先在原生侧重排一次
 * （`StrongReminderFlutterActivity.snooze` → `StrongAlarm.schedule`），队列只是
 * 让 Dart 下次起来时知道「这条被稍后过」。
 *
 * 队列文件保留上一版的格式（JSON 数组），所以升级前排在文件里的动作仍然能被读走。
 */
object StrongActions {
    /** 页面上按下的动作暂存在这里，交给 Dart 侧执行。 */
    const val ACTION_FILE = "strong_actions.json"

    const val ACTION_DONE = "done"
    const val ACTION_SNOOZE = "snooze"

    /** 「稍后」的默认分钟数；页面会把实际选的分钟数带过来。 */
    const val DEFAULT_SNOOZE_MINUTES = 5

    /**
     * 「稍后」重排用的闹钟 key。
     *
     * 前缀必须和 Dart 侧 `ReminderService.cancelStrongAlarm` 里的 `snooze:$taskId`
     * 一致：用户把任务勾完成时，那条稍后闹钟才撤得掉。
     */
    fun snoozeKey(taskId: String): String = "snooze:$taskId"

    /** 读出并清空待执行的动作（Dart 侧调用）。 */
    fun popActions(context: Context): String {
        val file = context.getFileStreamPath(ACTION_FILE)
        if (!file.exists()) return "[]"
        val text = runCatching { file.readText() }.getOrDefault("[]")
        runCatching { file.delete() }
        return text
    }

    /**
     * 记一条动作。写失败不抛：页面该关还是要关。
     *
     * [rescheduled] 只对「稍后」有意义：true 表示原生已经**立刻**把下一次闹钟
     * 排上了（见 `StrongReminderFlutterActivity.snooze`）。Dart 侧取走队列时看到
     * 这一位就不再排一遍，避免把提醒时间往后推第二次。
     */
    fun append(
        context: Context,
        taskId: String,
        action: String,
        minutes: Int = DEFAULT_SNOOZE_MINUTES,
        rescheduled: Boolean = false,
    ) {
        val file = context.getFileStreamPath(ACTION_FILE)
        val array = runCatching {
            JSONArray(if (file.exists()) file.readText() else "[]")
        }.getOrElse { JSONArray() }
        array.put(
            JSONObject()
                .put("taskId", taskId)
                .put("action", action)
                .put("minutes", minutes)
                .put("rescheduled", rescheduled)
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
