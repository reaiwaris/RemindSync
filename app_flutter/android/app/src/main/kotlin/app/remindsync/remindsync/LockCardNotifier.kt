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
 * 锁屏上的那张**待办卡片**（数据与时机）。
 *
 * ## 它是什么
 *
 * 到了某件待办的提前量（默认 3 小时）之前，锁屏上就显示接下来要做的待办——
 * 最多五条，样式和应用里的待办卡片一样（色胶囊 + 标题 + 时间）。
 * 窗口里没有待办时，卡片整个不出现。
 *
 * ## 为什么自己画
 *
 * 通知的外观由各家系统画：圆角、内边距、字号、展开态全都不一样，同一份内容
 * 在不同手机上差得很远（用户明确不要）。锁屏小组件只有原生 Android 14 支持，
 * ColorOS 这类 ROM 还没开放。所以改成自己画一个盖在锁屏上的页面
 * （见 [LockCardActivity]），由 [LockCardService] 负责什么时候挂上去。
 *
 * ## 数据从哪来
 *
 * Dart 把候选任务和提前量推过来（`app.remindsync/lockcard` 通道）。窗口怎么算、
 * 显示哪五条、什么时候该变，都在这里算——因为「过了 3 小时该收起」这件事必须
 * 在没有应用运行时也发生。
 *
 * 闹钟链（[scheduleNext]）就是为这件事排的：每次到一个「窗口会变」的时刻醒来，
 * 重算一次、让页面对一遍，再排下一次。
 */
object LockCardNotifier {

    /** 原生自己的偏好：快照、提前小时数、样式、上次渲染的签名。 */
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
            parsed.optString("position", "").takeIf { it.isNotEmpty() }?.let {
                writeStyle(context, STYLE_KEY_POSITION, it)
            }
            parsed.optString("scope", "").takeIf { it.isNotEmpty() }?.let {
                writeStyle(context, STYLE_KEY_SCOPE, it)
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
    ) {
        if (!bg.isNullOrEmpty()) writeStyle(context, STYLE_KEY_BG, bg)
        if (!position.isNullOrEmpty()) writeStyle(context, STYLE_KEY_POSITION, position)
        if (!scope.isNullOrEmpty()) writeStyle(context, STYLE_KEY_SCOPE, scope)
        if (dark != null) writeStyle(context, STYLE_KEY_DARK, if (dark) "1" else "0")
        // 样式变了要强制重画：签名只认内容，不认颜色。
        forgetSignature(context)
        sync(context)
    }

    /** 重新打开：按上一次推来的任务列表再算一次。 */
    fun resume(context: Context) {
        sync(context)
    }

    /** 关掉：收起卡片、撤掉闹钟、停掉服务。 */
    fun cancel(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_PAYLOAD)
            .remove(KEY_SIGNATURE)
            .remove(KEY_PENDING)
            .apply()
        cancelAlarm(context)
        LockCardActivity.dismiss(context)
        LockCardService.stop(context)
    }

    /**
     * 删掉 1.86.48 / 1.86.49 留下的通知渠道。
     *
     * 那两个版本用的是通知方案，渠道一旦建好就永远留在系统设置里。现在改成
     * 自绘锁屏页了，那条「锁屏待办」渠道只会让用户在通知设置里看到一个点了
     * 没反应的条目。
     */
    fun deleteLegacyChannel(context: Context) {
        if (android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.O) return
        runCatching {
            context.getSystemService(android.app.NotificationManager::class.java)
                ?.deleteNotificationChannel(LEGACY_CHANNEL_ID)
        }
    }

    /**
     * 重新算一遍：内容变了标一次「待提示」、排下一次闹钟、按需起停服务。
     *
     * 服务在有任务要盯的时候必须活着——只有它听着亮屏，卡片才能在用户点亮屏幕
     * 时弹出来。没有任务了就停掉，连带那条「正在运行」的通知一起消失。
     */
    fun sync(context: Context) {
        val payload = readPayload(context)
        if (payload == null) {
            cancelAlarm(context)
            LockCardActivity.dismiss(context)
            LockCardService.stop(context)
            return
        }
        val now = System.currentTimeMillis()
        val rows = rowsOf(context, now)
        val signature = signatureOf(rows)
        // 内容变了：标一次「待提示」，并且把当前可能挂着的那张收起来——
        // 免得用户看到的是旧内容。
        if (signature != readSignature(context)) {
            writeSignature(context, signature)
            setPending(context, rows.isNotEmpty())
            LockCardActivity.dismiss(context)
        }
        val tasks = payload.optJSONArray("tasks") ?: JSONArray()
        if (hasUpcoming(tasks, now)) {
            LockCardService.start(context)
        } else {
            LockCardActivity.dismiss(context)
            LockCardService.stop(context)
        }
        scheduleNext(context, tasks, hoursOf(context), now)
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

    /** 还有没到点的待办吗：没有就没什么可盯的，服务可以停。 */
    private fun hasUpcoming(tasks: JSONArray, now: Long): Boolean {
        for (index in 0 until tasks.length()) {
            val task = tasks.optJSONObject(index) ?: continue
            if (task.optLong("dueAt", 0L) > 0L) return true
        }
        return false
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
        val onlyWindow = scopeOf(context) == "window"
        val tasks = payload.optJSONArray("tasks") ?: return emptyList()
        val strings = payload.optJSONObject("strings") ?: JSONObject()

        val eligible = ArrayList<JSONObject>()
        for (index in 0 until tasks.length()) {
            val task = tasks.optJSONObject(index) ?: continue
            val due = task.optLong("dueAt", 0L)
            if (due <= 0L) continue
            if (onlyWindow && due > horizon) continue
            eligible.add(task)
        }
        val highlightIndex = 0
        return eligible.take(5).mapIndexed { index, task ->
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

    /** 锁屏卡片位置：`top` / `center` / `bottom`。 */
    fun positionOf(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_POSITION, "top") ?: "top"

    /** 显示范围：`all`（全部待办） / `window`（提前量内）。 */
    fun scopeOf(context: Context): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(STYLE_KEY_SCOPE, "all") ?: "all"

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

    /** 当前该用哪张底（给 [LockCardActivity] 用）。 */
    fun backgroundResOf(context: Context, dark: Boolean): Int =
        backgroundResOf(styleOf(context), dark)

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

}
