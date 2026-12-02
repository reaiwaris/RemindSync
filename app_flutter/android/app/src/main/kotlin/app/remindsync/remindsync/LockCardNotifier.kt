package app.remindsync.remindsync

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/**
 * 锁屏上的那张**待办卡片**（锁屏小组件）。
 *
 * ## 它是什么
 *
 * 到了某件待办的提前量（默认 3 小时）之前，锁屏上的小组件就开始显示接下来
 * 要做的待办——最多两条，样式和应用里的待办卡片一样（色胶囊 + 标题 + 时间）。
 * 窗口里没有待办时，小组件渲染成**全透明**（什么都不显示）。
 *
 * ## 为什么是小组件，不是通知
 *
 * 通知的外观由各家系统画：圆角、内边距、字号、展开态全都不一样，同一份内容
 * 在不同手机上差得很远。小组件是我们自己的 RemoteViews，尺寸和配色都由我们
 * 决定。代价是**需要用户在锁屏上添加一次**——Android 不允许应用自己往锁屏上
 * 塞小组件。
 *
 * ## 数据从哪来
 *
 * Dart 把候选任务和提前量推过来（`app.remindsync/lockcard` 通道）。窗口怎么算、
 * 显示哪两条、什么时候该变，都在这里算——因为「过了 3 小时该收起」这件事必须
 * 在没有应用运行时也发生。
 *
 * 闹钟链（[scheduleNext]）就是为这件事排的：每次到一个「窗口会变」的时刻醒来，
 * 重算一次、刷新一次小组件，再排下一次。
 */
object LockCardNotifier {

    /** 原生自己的偏好：快照、提前小时数、样式、上次渲染的签名。 */
    private const val PREFS = "remindsync_lockcard"
    private const val KEY_PAYLOAD = "payload"
    private const val KEY_HOURS = "hours"
    private const val KEY_SIGNATURE = "signature"

    /** 样式的两个键：背景档位（follow / none / glass）与明暗。 */
    private const val STYLE_KEY_BG = "bg"
    private const val STYLE_KEY_DARK = "dark"

    /** 闹钟链的动作。 */
    private const val ACTION_TICK = "app.remindsync.lockcard.TICK"
    private const val REQUEST_ALARM = 7711

    private const val HOUR_MILLIS = 3600_000L

    /** 1.86.48 / 1.86.49 用通知方案时建的渠道，启动时清掉。 */
    private const val LEGACY_CHANNEL_ID = "remindsync_lock_card"

    /** 强调色：最近那一条的标题和时间用它，和应用里的点缀色同一档。 */
    private val ACCENT = Color.parseColor("#F0A020")

    /** 卡面上的字色：浅色底用近黑、深色底用近白（和应用里的卡面同一套）。 */
    private val INK_LIGHT = Color.parseColor("#151515")
    private val INK_DARK = Color.parseColor("#F2F2F2")

    /** 一行要画的东西。算好之后交给 RemoteViews，不在这里碰视图。 */
    data class CardRow(
        val title: String,
        val time: String,
        val barColor: Int,
        val highlight: Boolean,
    )

    // —— 对外的入口 ——

    /** Dart 把新快照推过来：存下，然后立刻重算一次。 */
    fun update(context: Context, payload: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_PAYLOAD, payload)
            .apply()
        val parsed = runCatching { JSONObject(payload) }.getOrNull()
        if (parsed != null) {
            val hours = parsed.optInt("hours", -1)
            if (hours >= 0) writeHours(context, hours)
            parsed.optString("bg", "").takeIf { it.isNotEmpty() }?.let {
                writeStyle(context, STYLE_KEY_BG, it)
            }
            if (parsed.has("dark")) {
                writeStyle(context, STYLE_KEY_DARK, if (parsed.optBoolean("dark")) "1" else "0")
            }
            // 应用刚启动时推过来的这一份：强制重画一次。用户打开应用了，
            // 说明又想看这些待办了。
            if (parsed.optBoolean("reset", false)) forgetSignature(context)
        }
        sync(context)
    }

    /** 改了提前小时数：存下，然后重算一次。 */
    fun setHours(context: Context, hours: Int) {
        writeHours(context, hours)
        sync(context)
    }

    /** 改了卡片样式（背景 / 明暗）。 */
    fun setStyle(context: Context, bg: String?, dark: Boolean?) {
        if (!bg.isNullOrEmpty()) writeStyle(context, STYLE_KEY_BG, bg)
        if (dark != null) writeStyle(context, STYLE_KEY_DARK, if (dark) "1" else "0")
        // 样式变了要强制重画：签名只认内容，不认颜色。
        forgetSignature(context)
        sync(context)
    }

    /** 重新打开：按上一次推来的任务列表再算一次。 */
    fun resume(context: Context) {
        sync(context)
    }

    /** 关掉：清空小组件、撤掉闹钟。 */
    fun cancel(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_PAYLOAD)
            .remove(KEY_SIGNATURE)
            .apply()
        cancelAlarm(context)
        LockWidgetProvider.refreshAll(context)
    }

    /**
     * 删掉 1.86.48 / 1.86.49 留下的通知渠道。
     *
     * 那两个版本用的是通知方案，渠道一旦建好就永远留在系统设置里。现在改成
     * 小组件了，那条「锁屏待办」渠道只会让用户在通知设置里看到一个点了没反应
     * 的条目。
     */
    fun deleteLegacyChannel(context: Context) {
        if (android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.O) return
        runCatching {
            context.getSystemService(android.app.NotificationManager::class.java)
                ?.deleteNotificationChannel(LEGACY_CHANNEL_ID)
        }
    }

    /** 重新算一遍：要不要换内容、排下一次闹钟、刷新小组件。 */
    fun sync(context: Context) {
        val payload = readPayload(context)
        if (payload == null) {
            cancelAlarm(context)
            LockWidgetProvider.refreshAll(context)
            return
        }
        val now = System.currentTimeMillis()
        val rows = rowsOf(context, now)
        val signature = signatureOf(rows)
        // 内容没变就不重画：小组件每次 updateAppWidget 都会闪一下。
        if (signature != readSignature(context)) {
            writeSignature(context, signature)
            LockWidgetProvider.refreshAll(context)
        }
        scheduleNext(context, payload.optJSONArray("tasks") ?: JSONArray(), hoursOf(context), now)
    }

    /**
     * 现在该显示哪几行。空列表 = 什么都不显示。
     *
     * 窗口里 = 逾期未完成 + 提前量之内到点的。逾期的也算：它当然是要做的，
     * 只是晚了。
     */
    fun rowsOf(context: Context, now: Long): List<CardRow> {
        val payload = readPayload(context) ?: return emptyList()
        val hours = hoursOf(context)
        val horizon = now + hours * HOUR_MILLIS
        val tasks = payload.optJSONArray("tasks") ?: return emptyList()
        val strings = payload.optJSONObject("strings") ?: JSONObject()

        val eligible = ArrayList<JSONObject>()
        for (index in 0 until tasks.length()) {
            val task = tasks.optJSONObject(index) ?: continue
            val due = task.optLong("dueAt", 0L)
            if (due <= 0L) continue
            if (due > horizon) continue
            eligible.add(task)
        }
        val highlightIndex = 0
        return eligible.take(2).mapIndexed { index, task ->
            val custom = task.optString("priorityColor")
            val bar = if (custom.startsWith("#") && custom.length == 7) {
                runCatching { Color.parseColor(custom) }.getOrNull()
                    ?: if (isDarkStyle(context)) INK_DARK else INK_LIGHT
            } else {
                if (isDarkStyle(context)) INK_DARK else INK_LIGHT
            }
            CardRow(
                title = task.optString("title"),
                time = timeTextOf(task, now, strings),
                barColor = bar,
                highlight = index == highlightIndex,
            )
        }
    }

    /**
     * 画一张小组件。
     *
     * 没有待办时整块透明：锁屏上「不显示」就是什么都不画。小组件的槽位是
     * 系统按尺寸预留的，应用没法把它收起来——所以这里只有「画」和「不画」。
     */
    fun buildViews(context: Context, now: Long = System.currentTimeMillis()): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.lock_card)
        val rows = rowsOf(context, now)
        val dark = isDarkStyle(context)
        val ink = if (dark) INK_DARK else INK_LIGHT

        // 一行都没有：底也透明，两行都藏起来 —— 锁屏上什么都不出现。
        val background = if (rows.isEmpty()) {
            R.drawable.lock_card_bg_none
        } else {
            backgroundResOf(styleOf(context), dark)
        }
        views.setInt(R.id.lock_root, "setBackgroundResource", background)

        for (index in 0..1) {
            val prefix = if (index == 0) "lock1" else "lock2"
            val row = rows.getOrNull(index)
            if (row == null) {
                views.setViewVisibility(rowId(prefix), View.GONE)
            } else {
                views.setViewVisibility(rowId(prefix), View.VISIBLE)
                views.setTextViewText(id(prefix, "title"), row.title)
                views.setTextViewText(id(prefix, "time"), row.time)
                views.setTextColor(id(prefix, "title"), if (row.highlight) ACCENT else ink)
                views.setTextColor(id(prefix, "time"), if (row.highlight) ACCENT else ink)
                views.setInt(id(prefix, "bar"), "setColorFilter", row.barColor)
            }
        }

        // 点一下进应用。
        val launch = Intent(context, MainActivity::class.java)
            .setFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = PendingIntent.getActivity(
            context,
            0,
            launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        views.setOnClickPendingIntent(R.id.lock_root, pending)
        return views
    }

    // —— 时间列 ——

    /**
     * 右侧那一列的时间：今天只给「10:00」，明天给「明天 10:00」，
     * 更远给「9月3日 10:00」。
     *
     * 必须在这里自己算：应用可能好几天没开过，Dart 推过来的那串文字早就过期
     * 了（「明天 09:00」过了午夜就变成昨天）。格式串由 Dart 翻译好传过来。
     */
    private fun timeTextOf(task: JSONObject, now: Long, strings: JSONObject): String {
        val due = task.optLong("dueAt", 0L)
        val clock = clockOf(due)
        val dueCalendar = calendarOf(due)
        val nowCalendar = calendarOf(now)

        val sameDay = dueCalendar.get(Calendar.YEAR) == nowCalendar.get(Calendar.YEAR) &&
            dueCalendar.get(Calendar.DAY_OF_YEAR) == nowCalendar.get(Calendar.DAY_OF_YEAR)
        if (sameDay) return clock

        val tomorrow = calendarOf(now + 24L * HOUR_MILLIS)
        if (dueCalendar.get(Calendar.YEAR) == tomorrow.get(Calendar.YEAR) &&
            dueCalendar.get(Calendar.DAY_OF_YEAR) == tomorrow.get(Calendar.DAY_OF_YEAR)
        ) {
            return fill(
                strings.optString("tomorrow", "明天 {clock}"),
                mapOf("clock" to clock),
            )
        }
        return fill(
            strings.optString("date", "{month}月{day}日 {clock}"),
            mapOf(
                "month" to (dueCalendar.get(Calendar.MONTH) + 1).toString(),
                "day" to dueCalendar.get(Calendar.DAY_OF_MONTH).toString(),
                "clock" to clock,
            ),
        )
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

    /** 内容的指纹：一样就不重画，避免小组件闪。 */
    private fun signatureOf(rows: List<CardRow>): String {
        if (rows.isEmpty()) return ""
        val buffer = StringBuilder()
        for (row in rows) {
            buffer.append(row.title)
                .append('|')
                .append(row.time)
                .append('|')
                .append(row.highlight)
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
     *  * 一条待办**到点**了（时间列会从「10:00」变成别的写法）。
     *
     * 取最近的那个排上。到点后 [LockCardReceiver] 再跑一遍 [sync]，重新算、
     * 刷新小组件、重新排——链就这么自己延续下去，不需要应用参与。
     */
    private fun scheduleNext(context: Context, tasks: JSONArray, hours: Int, now: Long) {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        val pending = tickPending(context)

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
        context.getSystemService(AlarmManager::class.java)?.cancel(tickPending(context))
    }

    private fun tickPending(context: Context): PendingIntent {
        val intent = Intent(context, LockCardReceiver::class.java).setAction(ACTION_TICK)
        return PendingIntent.getBroadcast(
            context,
            REQUEST_ALARM,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    // —— 存储 ——

    private fun readPayload(context: Context): JSONObject? {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_PAYLOAD, null) ?: return null
        return runCatching { JSONObject(raw) }.getOrNull()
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

    fun forgetSignature(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_SIGNATURE)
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

    // —— 样式：背景档位 + 明暗 ——

    /** 读样式：`follow`（跟随应用）/ `none`（无背景）/ `glass`（毛玻璃）。 */
    private fun styleOf(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_BG, null) ?: "follow"

    /** 应用现在是深色还是浅色（Dart 那边算好推过来的）。 */
    private fun isDarkStyle(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_DARK, "0") == "1"

    private fun writeStyle(context: Context, key: String, value: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(key, value)
            .apply()
    }

    /** 按「背景档位 + 明暗」挑一张底。 */
    private fun backgroundResOf(style: String, dark: Boolean): Int = when (style) {
        "none" -> R.drawable.lock_card_bg_none
        "glass" -> if (dark) {
            R.drawable.lock_card_bg_glass_dark
        } else {
            R.drawable.lock_card_bg_glass_light
        }
        else -> if (dark) {
            R.drawable.lock_card_bg_follow_dark
        } else {
            R.drawable.lock_card_bg_follow_light
        }
    }

    // —— 布局 id ——

    private fun id(prefix: String, name: String): Int = when (name) {
        "title" -> if (prefix == "lock1") R.id.lock1_title else R.id.lock2_title
        "time" -> if (prefix == "lock1") R.id.lock1_time else R.id.lock2_time
        "bar" -> if (prefix == "lock1") R.id.lock1_bar else R.id.lock2_bar
        else -> 0
    }

    private fun rowId(prefix: String): Int =
        if (prefix == "lock1") R.id.lock_row1 else R.id.lock_row2
}
