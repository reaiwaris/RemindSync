package app.remindsync.remindsync

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

/**
 * 悬浮卡添加的任务，自己把提醒排上。
 *
 * 为什么不用 Flutter 的那套通知：用户点「添加」时应用可能根本没开着，等它下次
 * 打开才排程就等于「提醒丢了」。这里用系统的 AlarmManager 直接排，渠道独立，
 * 到点由 [QuickReminderReceiver] 自己发一条通知。
 *
 * 渠道 id 单独取名（`quick_native`），不会和 Flutter 那边的渠道冲突。
 */
object QuickReminder {

    const val CHANNEL_ID = "quick_native"
    private const val CHANNEL_NAME = "快捷添加的提醒"

    /** 排一条提醒；[remindMinutes] 是提前量。 */
    fun schedule(context: Context, id: Int, title: String, at: Long, remindMinutes: Int) {
        val whenAt = at - remindMinutes * 60_000L
        if (whenAt <= System.currentTimeMillis()) {
            // 时间已经过了：立刻发一条，别静默丢掉。
            show(context, title, "时间已到")
            return
        }
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val intent = Intent(context, QuickReminderReceiver::class.java).apply {
            putExtra("title", title)
            putExtra("id", id)
        }
        val pending = PendingIntent.getBroadcast(
            context,
            id,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !manager.canScheduleExactAlarms()) {
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, whenAt, pending)
            } else {
                manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, whenAt, pending)
            }
        } catch (error: SecurityException) {
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, whenAt, pending)
        }
        // 记下来：手机重启后 AlarmManager 会清空，[QuickBootReceiver] 靠这份记录重排。
        remember(context, id, title, at, remindMinutes)
    }

    /* ------------------------------------------------------------ 持久化 */

    private const val STORE = "remindsync_quick_alarms"

    private fun remember(context: Context, id: Int, title: String, at: Long, remind: Int) {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val array = org.json.JSONArray()
        runCatching {
            val old = org.json.JSONArray(prefs.getString("list", "[]"))
            for (i in 0 until old.length()) {
                val entry = old.optJSONObject(i) ?: continue
                if (entry.optInt("id") == id) continue
                array.put(entry)
            }
        }
        array.put(
            org.json.JSONObject()
                .put("id", id)
                .put("title", title)
                .put("at", at)
                .put("remind", remind),
        )
        prefs.edit().putString("list", array.toString()).apply()
    }

    /** 某条提醒已经响过，从记录里删掉。 */
    fun forget(context: Context, id: Int) {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val array = org.json.JSONArray()
        runCatching {
            val old = org.json.JSONArray(prefs.getString("list", "[]"))
            for (i in 0 until old.length()) {
                val entry = old.optJSONObject(i) ?: continue
                if (entry.optInt("id") == id) continue
                array.put(entry)
            }
        }
        prefs.edit().putString("list", array.toString()).apply()
    }

    /** 重启 / 升级后把还没到点的提醒重新排上。 */
    fun restore(context: Context) {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val array = runCatching {
            org.json.JSONArray(prefs.getString("list", "[]"))
        }.getOrElse { return }
        val now = System.currentTimeMillis()
        val keep = org.json.JSONArray()
        for (i in 0 until array.length()) {
            val entry = array.optJSONObject(i) ?: continue
            val at = entry.optLong("at")
            val title = entry.optString("title")
            val id = entry.optInt("id")
            val remind = entry.optInt("remind", 5)
            // 已经过期的直接丢掉；剩下的重新排。
            if (at - remind * 60_000L <= now - 60_000L) continue
            keep.put(entry)
            schedule(context, id, title, at, remind)
        }
        prefs.edit().putString("list", keep.toString()).apply()
    }

    /** 发一条普通通知（点开回到应用）。 */
    fun show(context: Context, title: String, body: String) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                CHANNEL_NAME,
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "不用打开应用就添加的任务，到点时用它提醒"
                enableVibration(true)
            }
            manager.createNotificationChannel(channel)
        }

        val open = Intent(context, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val content = PendingIntent.getActivity(
            context,
            0,
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(body)
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(content)
            .build()

        try {
            manager.notify(System.currentTimeMillis().toInt(), notification)
        } catch (_: SecurityException) {
            // 没有通知权限就安静地算了；任务本身已经在队列里。
        }
    }
}

/** 到点被 AlarmManager 叫醒，发一条提醒。 */
class QuickReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val title = intent.getStringExtra("title").orEmpty()
        if (title.isEmpty()) return
        QuickReminder.show(context, title, "到点了")
        // 响过就不再重排，记录里删掉。
        QuickReminder.forget(context, intent.getIntExtra("id", 0))
    }
}

/**
 * 开机 / 应用升级后，把悬浮卡排的提醒重新排上。
 *
 * AlarmManager 里的闹钟在重启后会全部丢掉；不重排的话，用户「昨天加的提醒」
 * 今天就不会响了。
 */
class QuickBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED ||
            intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            QuickReminder.restore(context)
            // 强提醒用的是 AlarmManager 的闹钟，重启后同样会丢；不重排的话
            // 「明天早上的强提醒」开机后就不会响了。
            StrongAlarm.restore(context)
        }
    }
}
