package app.remindsync.remindsync

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/**
 * 锁屏上常驻的那张**待办卡片**。
 *
 * ## 它是什么
 *
 * 到了某件待办的提前量（默认 3 小时）之前，锁屏上挂一张卡片，写着接下来要做的
 * 待办——最多两条，样式和应用里的待办卡片一样（圆角卡 + 优先级色条 + 标题 +
 * 时间行）。点一下进应用。窗口里没有待办，卡片自己撤掉。
 *
 * ## 为什么形状在原生这边算
 *
 * 「提前 3 小时开始出现」「到点了撤掉」这两件事必须**没有应用运行也能发生**：
 * 用户锁着屏等一个 3 小时后要做的事，那 3 个小时里他不会打开应用。
 *
 * 所以 Dart 只负责把**候选任务**和**提前量**推过来（`app.remindsync/lockcard`
 * 通道），剩下的事全在这里：
 *
 *  * 算窗口 = `[现在, 现在 + 提前量]`；
 *  * 挂上 / 撤下通知；
 *  * 用 [AlarmManager] 排下一次「窗口会变」的时刻，到点再自己算一遍。
 *
 * 这条闹钟链是自我延续的：每次醒来都重排下一次，所以不需要应用参与。
 *
 * ## 用户划掉之后不再冒出来
 *
 * 系统没有「通知被划掉」的回调（那需要通知监听权限）。所以这里用**内容签名**
 * 代替：挂过一次之后把签名记下来，内容没变就不再重挂——用户划掉的那张就
 * 不会因为应用又同步了一次数据而重新弹出来。
 *
 * 内容真的变了（换了待办、或者那条到点了、时间行从「18:00」变成
 * 「逾期 · 18:00」），签名就变了，卡片会重新出现。
 */
object LockCardNotifier {

    /** 通知渠道 id。 */
    const val CHANNEL_ID = "remindsync_lock_card"

    /** 通知 id：固定一个，重复挂就是替换同一张。 */
    private const val NOTIFICATION_ID = 20260901

    /** 原生自己的偏好：快照、提前小时数、「上次挂过什么」。 */
    private const val PREFS = "remindsync_lockcard"
    private const val KEY_PAYLOAD = "payload"
    private const val KEY_HOURS = "hours"
    private const val KEY_SIGNATURE = "signature"

    /** 闹钟链的动作。 */
    private const val ACTION_TICK = "app.remindsync.lockcard.TICK"
    private const val REQUEST_ALARM = 7711

    private const val HOUR_MILLIS = 3600_000L

    // —— 对外的三个入口 ——

    /** Dart 把新快照推过来：存下，然后立刻重算一次。 */
    fun update(context: Context, payload: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_PAYLOAD, payload)
            .apply()
        val parsed = try {
            JSONObject(payload)
        } catch (_: Exception) {
            null
        }
        if (parsed != null) {
            // 提前小时数：原生自己存一份。这样用户在外观页把 3 小时改成 6 小时时，
            // 不用重新推一遍任务列表——改个数字就够了。
            val hours = parsed.optInt("hours", -1)
            if (hours >= 0) writeHours(context, hours)
            // 应用刚启动时推过来的这一份：把「用户划掉过」忘掉。用户打开了应用，
            // 说明又想看这些待办了——划掉的那张应该重新回来。
            if (parsed.optBoolean("reset", false)) {
                forgetDismissal(context)
            }
        }
        sync(context)
    }

    /** 改了提前小时数：存下，然后重算一次。 */
    fun setHours(context: Context, hours: Int) {
        writeHours(context, hours)
        sync(context)
    }

    /** 重新打开：按上一次推来的任务列表再算一次。 */
    fun resume(context: Context) {
        sync(context)
    }

    /** 收起来：撤掉通知、撤掉闹钟。 */
    fun cancel(context: Context) {
        NotificationManagerCompatProxy.cancel(context, NOTIFICATION_ID)
        cancelAlarm(context)
        forgetDismissal(context)
    }

    /** 重新算一遍：挂上 / 撤下通知，并排下一次闹钟。 */
    fun sync(context: Context) {
        val payload = readPayload(context)
        if (payload == null) {
            cancel(context)
            return
        }
        val hours = hoursOf(context)
        val tasks = payload.optJSONArray("tasks") ?: JSONArray()
        val strings = payload.optJSONObject("strings") ?: JSONObject()
        val now = System.currentTimeMillis()
        val horizon = now + hours * HOUR_MILLIS

        // 窗口里 = 逾期未完成 + 提前量之内到点的。
        //
        // 逾期的也算：它当然是要做的，只是晚了。窗口外的（还没到提前量的）不进
        // 候选，但它们**决定了下一次闹钟排在什么时候**（见 scheduleNext）。
        val eligible = ArrayList<JSONObject>()
        for (index in 0 until tasks.length()) {
            val task = tasks.optJSONObject(index) ?: continue
            val due = task.optLong("dueAt", 0L)
            if (due <= 0L) continue
            if (due > horizon) continue
            eligible.add(task)
        }

        if (eligible.isEmpty()) {
            NotificationManagerCompatProxy.cancel(context, NOTIFICATION_ID)
            // 窗口空了：把签名也忘掉。下次再有待办进窗口，它应该重新出现，
            // 而不是被上一次「用户划掉过」挡住。
            forgetDismissal(context)
        } else {
            val shown = eligible.take(2)
            val signature = signatureOf(shown, now, strings)
            if (signature != readSignature(context)) {
                post(context, shown, strings, now)
                writeSignature(context, signature)
            }
        }
        scheduleNext(context, tasks, hours, now)
    }

    /** 开机之后把「用户划掉过」忘掉：重启了，用户可能又想看一眼。 */
    fun forgetDismissal(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_SIGNATURE)
            .apply()
    }

    // —— 通知 ——

    private fun post(
        context: Context,
        shown: List<JSONObject>,
        strings: JSONObject,
        now: Long,
    ) {
        ensureChannel(context)
        val views = RemoteViews(context.packageName, R.layout.lock_card)
        for (index in 0..1) {
            val prefix = if (index == 0) "lock1" else "lock2"
            if (index < shown.size) {
                views.setViewVisibility(rowId(prefix), View.VISIBLE)
                fillRow(views, prefix, shown[index], strings, now)
            } else {
                views.setViewVisibility(rowId(prefix), View.GONE)
            }
        }

        val launch = Intent(context, MainActivity::class.java)
            .setFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = PendingIntent.getActivity(
            context,
            0,
            launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setContentTitle("RemindSync")
            .setContentText(shown.firstOrNull()?.optString("title") ?: "")
            .setCustomContentView(views)
            // 展开态用同一份视图：锁屏上系统默认摊开的正是这一块，两张卡都在。
            .setCustomBigContentView(views)
            .setStyle(NotificationCompat.DecoratedCustomViewStyle())
            .setContentIntent(pending)
            // 点一下进应用，卡片随之消失。
            .setAutoCancel(true)
            // 不是 ongoing：用户左右一划就能把它收起来。
            .setOngoing(false)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
        NotificationManagerCompatProxy.notify(context, NOTIFICATION_ID, notification)
    }

    /** 往一行里填：标题、时间行、优先级色条、提醒数。 */
    private fun fillRow(
        views: RemoteViews,
        prefix: String,
        task: JSONObject,
        strings: JSONObject,
        now: Long,
    ) {
        views.setTextViewText(id(prefix, "title"), task.optString("title"))
        val meta = metaFor(task, now, strings)
        views.setTextViewText(id(prefix, "meta"), meta)

        val count = task.optInt("count", 0)
        val countVisible = if (count > 0) View.VISIBLE else View.GONE
        views.setTextViewText(id(prefix, "count"), if (count > 0) count.toString() else "")
        views.setViewVisibility(id(prefix, "count"), countVisible)
        views.setViewVisibility(id(prefix, "bell"), countVisible)

        // 和应用卡片一样：逾期用警告三角，正常用时钟。
        val overdue = task.optLong("dueAt", 0L) < now
        views.setViewVisibility(id(prefix, "warn"), if (overdue) View.VISIBLE else View.GONE)
        views.setViewVisibility(id(prefix, "clock"), if (!overdue) View.VISIBLE else View.GONE)

        // 强提醒只改颜色：把那颗铃铛染红，和应用内卡片一致。
        val strong = task.optBoolean("strong", false)
        val bellColor = if (strong) Color.parseColor("#E5484D") else Color.TRANSPARENT
        views.setInt(id(prefix, "bell"), "setColorFilter", bellColor)

        // 用户可以在外观里改四个优先级颜色，快照里带了十六进制值。
        val custom = task.optString("priorityColor")
        if (custom.startsWith("#") && custom.length == 7) {
            val color = Color.parseColor(custom)
            for (bar in barIds(prefix)) {
                views.setInt(bar, "setColorFilter", color)
            }
        }
        val wanted = when (task.optString("priority")) {
            "high" -> 0
            "medium" -> 1
            "low" -> 2
            else -> 3
        }
        for ((slot, bar) in barIds(prefix).withIndex()) {
            views.setViewVisibility(bar, if (slot == wanted) View.VISIBLE else View.GONE)
        }
    }

    /**
     * 卡片时间行：逾期 / 今天 / 明天 / 某月某日 + 时分，重复任务前面加规则名。
     *
     * 和 Dart 那边（`WidgetBridge.metaFor`）是同一套口径——但这里**必须自己算**：
     * 应用可能好几天没开过，Dart 推过来的那串文字早就过期了（「明天 09:00」
     * 过了午夜就变成昨天）。格式串由 Dart 翻译好传过来，这里只负责替换。
     */
    private fun metaFor(task: JSONObject, now: Long, strings: JSONObject): String {
        val due = task.optLong("dueAt", 0L)
        val clock = clockOf(due)
        val dueCalendar = calendarOf(due)
        val nowCalendar = calendarOf(now)

        val sameDay = dueCalendar.get(Calendar.YEAR) == nowCalendar.get(Calendar.YEAR) &&
            dueCalendar.get(Calendar.DAY_OF_YEAR) == nowCalendar.get(Calendar.DAY_OF_YEAR)
        val tomorrow = calendarOf(now + 24L * HOUR_MILLIS)

        val body = when {
            due < now -> fill(
                strings.optString("overdue", "逾期 · {clock}"),
                mapOf("clock" to clock),
            )
            sameDay -> clock
            dueCalendar.get(Calendar.YEAR) == tomorrow.get(Calendar.YEAR) &&
                dueCalendar.get(Calendar.DAY_OF_YEAR) == tomorrow.get(Calendar.DAY_OF_YEAR) -> fill(
                strings.optString("tomorrow", "明天 {clock}"),
                mapOf("clock" to clock),
            )
            else -> fill(
                strings.optString("date", "{month}月{day}日 {clock}"),
                mapOf(
                    "month" to (dueCalendar.get(Calendar.MONTH) + 1).toString(),
                    "day" to dueCalendar.get(Calendar.DAY_OF_MONTH).toString(),
                    "clock" to clock,
                ),
            )
        }
        val repeat = task.optString("repeat", "")
        return if (repeat.isEmpty()) body else "$repeat · $body"
    }

    private fun fill(template: String, values: Map<String, String>): String {
        var text = template
        for ((key, value) in values) {
            text = text.replace("{$key}", value)
        }
        return text
    }

    private fun clockOf(millis: Long): String {
        val calendar = calendarOf(millis)
        return String.format(
            "%02d:%02d",
            calendar.get(Calendar.HOUR_OF_DAY),
            calendar.get(Calendar.MINUTE),
        )
    }

    private fun calendarOf(millis: Long): Calendar =
        Calendar.getInstance().apply { timeInMillis = millis }

    // —— 内容签名：判断「这一张是不是刚才那张」 ——

    /**
     * 签名里带了时间行：一条待办到点时，时间行从「18:00」变成「逾期 · 18:00」，
     * 那时候卡片应该重新出现一次——到点了，该看了。
     */
    private fun signatureOf(shown: List<JSONObject>, now: Long, strings: JSONObject): String {
        val buffer = StringBuilder()
        for (task in shown) {
            buffer.append(task.optString("title"))
                .append('|')
                .append(task.optLong("dueAt", 0L))
                .append('|')
                .append(metaFor(task, now, strings))
                .append(';')
        }
        return buffer.toString()
    }

    // —— 闹钟链 ——

    /**
     * 排下一次「窗口会变」的时刻。
     *
     * 窗口变了的时刻只有两个：
     *
     *  * 一条待办**进入**窗口（`到点时刻 - 提前量`）；
     *  * 一条待办**到点**了（时间行会从「18:00」变成「逾期 · 18:00」）。
     *
     * 取最近的那个排上。到点后 [LockCardReceiver] 会再跑一遍 [sync]，重新算、
     * 重新排——链就这么自己延续下去，不需要应用参与。
     */
    private fun scheduleNext(context: Context, tasks: JSONArray, hours: Int, now: Long) {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        val intent = Intent(context, LockCardReceiver::class.java).setAction(ACTION_TICK)
        val pending = PendingIntent.getBroadcast(
            context,
            REQUEST_ALARM,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        var next = Long.MAX_VALUE
        for (index in 0 until tasks.length()) {
            val task = tasks.optJSONObject(index) ?: continue
            val due = task.optLong("dueAt", 0L)
            if (due <= 0L) continue
            val enter = due - hours * HOUR_MILLIS
            if (enter > now && enter < next) next = enter
            if (due > now && due < next) next = due
        }
        if (next == Long.MAX_VALUE) {
            manager.cancel(pending)
            return
        }
        try {
            manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending)
        } catch (_: SecurityException) {
            // 没有精确闹钟权限：退化成不精确的，最多晚几分钟。
            try {
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending)
            } catch (_: Exception) {
                // 连不精确的都不行：这一轮就没有下次了，等应用下次同步再说。
            }
        }
    }

    private fun cancelAlarm(context: Context) {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        val intent = Intent(context, LockCardReceiver::class.java).setAction(ACTION_TICK)
        val pending = PendingIntent.getBroadcast(
            context,
            REQUEST_ALARM,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        manager.cancel(pending)
    }

    // —— 存储 ——

    private fun readPayload(context: Context): JSONObject? {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_PAYLOAD, null) ?: return null
        return try {
            JSONObject(raw)
        } catch (_: Exception) {
            null
        }
    }

    private fun readSignature(context: Context): String? =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_SIGNATURE, null)

    private fun writeSignature(context: Context, signature: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_SIGNATURE, signature)
            .apply()
    }

    /** 当前生效的提前小时数。 */
    private fun hoursOf(context: Context): Int {
        val stored = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getInt(KEY_HOURS, 3)
        return stored.coerceAtLeast(0)
    }

    private fun writeHours(context: Context, hours: Int) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putInt(KEY_HOURS, hours)
            .apply()
    }

    // —— 渠道 ——

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "锁屏待办",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "锁屏上常驻的接下来要做的待办"
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
            lockscreenVisibility = NotificationCompat.VISIBILITY_PUBLIC
        }
        manager.createNotificationChannel(channel)
    }

    // —— 布局 id ——

    private fun id(prefix: String, name: String): Int = when (name) {
        "title" -> if (prefix == "lock1") R.id.lock1_title else R.id.lock2_title
        "meta" -> if (prefix == "lock1") R.id.lock1_meta else R.id.lock2_meta
        "warn" -> if (prefix == "lock1") R.id.lock1_warn else R.id.lock2_warn
        "clock" -> if (prefix == "lock1") R.id.lock1_clock else R.id.lock2_clock
        "bell" -> if (prefix == "lock1") R.id.lock1_bell else R.id.lock2_bell
        "count" -> if (prefix == "lock1") R.id.lock1_count else R.id.lock2_count
        else -> 0
    }

    private fun rowId(prefix: String): Int =
        if (prefix == "lock1") R.id.lock_row1 else R.id.lock_row2

    private fun barIds(prefix: String): IntArray = if (prefix == "lock1") {
        intArrayOf(
            R.id.lock1_bar_high, R.id.lock1_bar_medium,
            R.id.lock1_bar_low, R.id.lock1_bar_none,
        )
    } else {
        intArrayOf(
            R.id.lock2_bar_high, R.id.lock2_bar_medium,
            R.id.lock2_bar_low, R.id.lock2_bar_none,
        )
    }
}

/**
 * 发通知 / 撤通知的小封装。
 *
 * 单独抽出来是为了让上面那段逻辑读起来干净一点，也让「没有 POST_NOTIFICATIONS
 * 权限」这件事只有一个地方兜。
 */
private object NotificationManagerCompatProxy {
    fun notify(context: Context, id: Int, notification: android.app.Notification) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        try {
            manager.notify(id, notification)
        } catch (_: SecurityException) {
            // Android 13+ 没给通知权限：发不出去就算了，不能因此崩掉。
        }
    }

    fun cancel(context: Context, id: Int) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        try {
            manager.cancel(id)
        } catch (_: Exception) {
        }
    }
}
