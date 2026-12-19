package app.remindsync.remindsync

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/**
 * 锁屏清单（数据和内容分组）。
 *
 * 内容由 [LockCardService] 的常驻浮层绘制：最近逾期 2 条 + 今天还剩的待办，
 * 最多五条；没有应用图标 / 名称，不会折叠，也不拦截锁屏触摸。第三方应用
 * 不能直接画进系统锁屏时钟 / 小组件层，常驻浮层是通用做法。
 *
 * 跨天时闹钟链会醒来，重算「最近逾期 / 今天还剩」并更新浮层。
 */
object LockCardNotifier {

    /** 原生自己的偏好：快照、提前小时数、样式、上次渲染的签名。 */
    /** 锁屏清单暂时停用；恢复时和 Dart 侧 featureEnabled 一起改回 true。 */
    private const val FEATURE_ENABLED = false

    private const val PREFS = "remindsync_lockcard"
    private const val KEY_PAYLOAD = "payload"
    private const val KEY_HOURS = "hours"
    private const val KEY_SIGNATURE = "signature"

    /**
     * 有没有「还没给用户看过」的新内容。
     *
     * 卡片不再每次锁屏都挂上去——那会把锁屏时钟顶掉，用户必须上滑才能看时间，
     * 太打扰。现在只有**内容变了**（有新安排进入提前量）才标一次，用户下次
     * 点亮屏幕时提示一下，看完就消。
     */
    private const val KEY_PENDING = "pending"

    /** 样式的两个键：背景档位（follow / none / glass）与明暗。 */
    private const val STYLE_KEY_BG = "bg"
    private const val STYLE_KEY_DARK = "dark"
    private const val STYLE_KEY_POSITION = "position"
    private const val STYLE_KEY_SCOPE = "scope"
    private const val STYLE_KEY_RADIUS = "radius"
    private const val STYLE_KEY_OPACITY = "opacity"
    private const val STYLE_KEY_OFFSET = "offset"

    /** 闹钟链的动作。 */
    private const val ACTION_TICK = "app.remindsync.lockcard.TICK"
    private const val ACTION_KEEP_ALIVE = "app.remindsync.lockcard.KEEP_ALIVE"
    private const val REQUEST_ALARM = 7711
    private const val REQUEST_KEEP_ALIVE = 7712
    private const val KEEP_ALIVE_MILLIS = 15 * 60 * 1000L

    private const val HOUR_MILLIS = 3600_000L

    /** 1.86.48 / 1.86.49 用通知方案时建的渠道，启动时清掉。 */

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

    /** 锁屏清单的两段：最近逾期的两条，加上今天还没做完的。 */
    data class CardContent(
        val overdue: List<CardRow>,
        val today: List<CardRow>,
    ) {
        val rows: List<CardRow> get() = overdue + today
    }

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
            parsed.optString("position", "").takeIf { it.isNotEmpty() }?.let {
                writeStyle(context, STYLE_KEY_POSITION, it)
            }
            parsed.optString("scope", "").takeIf { it.isNotEmpty() }?.let {
                writeStyle(context, STYLE_KEY_SCOPE, it)
            }
            if (parsed.has("radius")) {
                writeStyle(context, STYLE_KEY_RADIUS, parsed.optInt("radius", 22).toString())
            }
            if (parsed.has("opacity")) {
                writeStyle(context, STYLE_KEY_OPACITY, parsed.optInt("opacity", 100).toString())
            }
            if (parsed.has("offset")) {
                writeStyle(context, STYLE_KEY_OFFSET, parsed.optInt("offset", 0).toString())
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
    fun setStyle(
        context: Context,
        bg: String?,
        dark: Boolean?,
        position: String? = null,
        scope: String? = null,
        radius: Int? = null,
        opacity: Int? = null,
        offset: Int? = null,
    ) {
        if (!bg.isNullOrEmpty()) writeStyle(context, STYLE_KEY_BG, bg)
        if (!position.isNullOrEmpty()) writeStyle(context, STYLE_KEY_POSITION, position)
        if (!scope.isNullOrEmpty()) writeStyle(context, STYLE_KEY_SCOPE, scope)
        if (radius != null) writeStyle(context, STYLE_KEY_RADIUS, radius.toString())
        if (opacity != null) writeStyle(context, STYLE_KEY_OPACITY, opacity.toString())
        if (offset != null) writeStyle(context, STYLE_KEY_OFFSET, offset.toString())
        if (dark != null) writeStyle(context, STYLE_KEY_DARK, if (dark) "1" else "0")
        // 样式变了要强制重画：签名只认内容，不认颜色。
        forgetSignature(context)
        sync(context)
    }

    /** 重新打开：按上一次推来的任务列表再算一次。 */
    fun resume(context: Context) {
        sync(context)
    }

    /** 关掉：收起浮层、撤掉闹钟、停掉常驻服务。 */
    fun cancel(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_PAYLOAD)
            .remove(KEY_SIGNATURE)
            .remove(KEY_PENDING)
            .apply()
        cancelAlarm(context)
        cancelKeepAlive(context)
        LockCardService.stop(context)
        cancelLegacyNotifications(context)
    }

    /**
     * 删掉 1.86.48 / 1.86.49 留下的通知渠道。
     *
     * 那两个版本用的是通知方案，渠道一旦建好就永远留在系统设置里。现在改成
     * 自绘锁屏页了，那条「锁屏待办」渠道只会让用户在通知设置里看到一个点了
     * 没反应的条目。
     */
    fun deleteLegacyChannel(context: Context) {
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
            val manager = context.getSystemService(android.app.NotificationManager::class.java)
            manager?.deleteNotificationChannel("remindsync_lock_card")
            manager?.deleteNotificationChannel("lock_card_service")
            manager?.deleteNotificationChannel("lock_card_list")
            manager?.deleteNotificationChannel("lock_card_list_v2")
        }
        cancelLegacyNotifications(context)
    }

    /** 1.86.69 / 1.86.70 留下的锁屏通知 ID，升级后清掉。 */
    fun cancelLegacyNotifications(context: Context) {
        val manager = context.getSystemService(android.app.NotificationManager::class.java)
        manager?.cancel(20260902)
        manager?.cancel(20260903)
    }

    /**
     * 重新算一遍：内容变了标一次「待提示」、排下一次闹钟、按需起停服务。
     *
     * 服务在有任务要盯的时候必须活着——只有它听着亮屏，卡片才能在用户点亮屏幕
     * 时弹出来。没有任务了就停掉，连带那条「正在运行」的通知一起消失。
     */
    fun sync(context: Context) {
        if (!FEATURE_ENABLED) {
            cancelAlarm(context)
            cancelKeepAlive(context)
            LockCardService.stop(context)
            return
        }
        val payload = readPayload(context)
        if (payload == null) {
            cancelAlarm(context)
            cancelKeepAlive(context)
            LockCardService.stop(context)
            return
        }
        // 常驻服务负责在锁屏上挂一个不拦截触摸的浮层；它会自己听亮屏 / 解锁。
        // 服务启动时顺便刷新一次当前内容。
        LockCardService.start(context)
        val now = System.currentTimeMillis()
        scheduleMidnight(context, now)
        scheduleKeepAlive(context, now)
    }

    /** 标 / 清「还没给用户看过的新内容」。 */
    fun setPending(context: Context, pending: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_PENDING, pending)
            .apply()
    }

    /**
     * 取一次「待提示」并把它消掉。
     *
     * 一次内容只提示一次：用户看完（或者上滑收起、解锁）之后，同一条内容不会
     * 再冒出来；只有真的来了新安排才会再提示。
     */
    fun consumePending(context: Context): Boolean {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_PENDING, false)) return false
        prefs.edit().putBoolean(KEY_PENDING, false).apply()
        return true
    }

    /**
     * 锁屏上显示的内容：最多两条「最近逾期」（今天以前的），
     * 下方是「今天还剩」的未完成待办；总共最多五条。
     *
     * 不再按提前小时数筛：今天的内容直接显示，不要求用户先等几个小时。
     */
    fun contentOf(context: Context, now: Long): CardContent {
        val payload = readPayload(context) ?: return CardContent(emptyList(), emptyList())
        val tasks = payload.optJSONArray("tasks") ?: return CardContent(emptyList(), emptyList())
        val strings = payload.optJSONObject("strings") ?: JSONObject()

        val startOfToday = Calendar.getInstance().apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val startOfTomorrow = Calendar.getInstance().apply {
            timeInMillis = startOfToday
            add(Calendar.DAY_OF_YEAR, 1)
        }.timeInMillis

        val all = ArrayList<JSONObject>()
        for (index in 0 until tasks.length()) {
            val task = tasks.optJSONObject(index) ?: continue
            val due = task.optLong("dueAt", 0L)
            if (due > 0L) all.add(task)
        }
        val overdueTasks = all
            .filter { it.optLong("dueAt", 0L) < startOfToday }
            .sortedByDescending { it.optLong("dueAt", 0L) }
            .take(2)
        val todaySlots = (5 - overdueTasks.size).coerceAtLeast(0)
        val todayTasks = all
            .filter {
                val due = it.optLong("dueAt", 0L)
                due >= startOfToday && due < startOfTomorrow
            }
            .sortedBy { it.optLong("dueAt", 0L) }
            .take(todaySlots)

        fun row(task: JSONObject, highlight: Boolean): CardRow {
            val custom = task.optString("priorityColor")
            val fallback = if (isDarkStyle(context)) INK_DARK else INK_LIGHT
            val bar = if (custom.startsWith("#") && custom.length == 7) {
                runCatching { Color.parseColor(custom) }.getOrNull() ?: fallback
            } else {
                fallback
            }
            return CardRow(
                title = task.optString("title"),
                time = timeTextOf(task, now, strings),
                barColor = bar,
                highlight = highlight,
            )
        }

        val overdue = overdueTasks.mapIndexed { index, task -> row(task, index == 0) }
        val today = todayTasks.mapIndexed { index, task -> row(task, overdue.isEmpty() && index == 0) }
        return CardContent(overdue, today)
    }

    fun rowsOf(context: Context, now: Long): List<CardRow> = contentOf(context, now).rows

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
    /** 内容按「今天」分组，跨天才会变；每天零点醒一次重算。 */
    private fun scheduleMidnight(context: Context, now: Long) {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        val pending = tickPending(context)
        val next = Calendar.getInstance().apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            add(Calendar.DAY_OF_YEAR, 1)
        }.timeInMillis
        try {
            manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending)
        } catch (_: SecurityException) {
            try {
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending)
            } catch (_: Exception) {
                // 没有下次就等应用再同步。
            }
        }
    }

    /**
     * 自愈心跳：部分国产 ROM 会把前台服务也清掉。每 15 分钟闹一次；服务不在
     * 就重新拉起来，在就只刷新内容。不是给用户看的提醒，所以用静默的闹钟。
     */
    private fun scheduleKeepAlive(context: Context, now: Long) {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        val pending = keepAlivePending(context)
        val next = now + KEEP_ALIVE_MILLIS
        try {
            manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending)
        } catch (_: SecurityException) {
            try {
                manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, pending)
            } catch (_: Exception) {
                // 没有权限就等下次应用同步再续；服务本身还在跑。
            }
        }
    }

    private fun cancelKeepAlive(context: Context) {
        context.getSystemService(AlarmManager::class.java)?.cancel(keepAlivePending(context))
    }

    private fun keepAlivePending(context: Context): PendingIntent {
        val intent = Intent(context, LockCardReceiver::class.java).setAction(ACTION_KEEP_ALIVE)
        return PendingIntent.getBroadcast(
            context,
            REQUEST_KEEP_ALIVE,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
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
    fun styleOf(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_BG, null) ?: "follow"

    /** 锁屏卡片位置：`top` / `center` / `bottom`。 */
    fun positionOf(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_POSITION, "top") ?: "top"

    /** 显示范围：`all`（全部待办） / `window`（提前量内）。 */
    fun scopeOf(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_SCOPE, "all") ?: "all"

    /** 锁屏清单的圆角（dp）：8–40 连续可调。 */
    fun radiusOf(context: Context): Int =
        (context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_RADIUS, "22")?.toIntOrNull() ?: 22).coerceIn(8, 40)

    /** 卡片背景透明度：0–100。 */
    fun opacityOf(context: Context): Int =
        (context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_OPACITY, "100")?.toIntOrNull() ?: 100).coerceIn(0, 100)

    /** 纵向位置：0 最靠上，100 最靠下。 */
    fun offsetOf(context: Context): Int =
        (context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_OFFSET, "0")?.toIntOrNull() ?: 0).coerceIn(0, 100)

    /** 当前语言的一条文案；由 Dart 按语言传过来，原生没有 i18n。 */
    fun stringOf(context: Context, key: String, fallback: String): String {
        val payload = readPayload(context) ?: return fallback
        return payload.optJSONObject("strings")?.optString(key, fallback) ?: fallback
    }

    /** 通知标题 / 浮层标题。 */
    fun titleOf(context: Context): String = stringOf(context, "lockTitle", "锁屏清单")

    /** 应用现在是深色还是浅色（Dart 那边算好推过来的）。 */
    fun isDarkStyle(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_DARK, "0") == "1"

    private fun writeStyle(context: Context, key: String, value: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(key, value)
            .apply()
    }

    // —— 布局 id ——

}
