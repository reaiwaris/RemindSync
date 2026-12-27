package app.remindsync.remindsync

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject

/**
 * 强提醒的「到点弹全屏」通道。
 *
 * ## 为什么不用通知插件的 fullScreenIntent
 *
 * `AndroidNotificationDetails.fullScreenIntent: true` 的全屏意图由插件生成，指向的
 * 永远是 **MainActivity**：主界面一旦带 `showWhenLocked`，锁屏上看到的就是整个
 * 应用（任务列表、设置全在里面）。这是「锁屏不解锁也能看到应用内容」的根因。
 *
 * 现在：
 *  * MainActivity **没有** `showWhenLocked` —— 锁屏上永远不会出现应用主界面；
 *  * 强提醒由这里自己发一条**原生全屏 Intent 通知**，全屏意图指向
 *    [StrongReminderFlutterActivity]（独立 FlutterActivity，跑的是应用原本那个
 *    提醒页：同样的视觉、上滑关闭、右滑完成）；
 *  * 通知渠道 importance = MAX、锁屏可见性 PUBLIC、有「勿扰」访问权时
 *    `setBypassDnd(true)`、category = alarm —— 和系统闹钟一个待遇。
 *
 * 精确闹钟在重启后会被清空，所以排程时会记一份（[restore]），开机广播重排。
 */
object StrongAlarm {
    const val EXTRA_TASK_ID = "strongTaskId"
    const val EXTRA_KEY = "strongKey"
    const val EXTRA_TITLE = "strongTitle"
    const val EXTRA_BODY = "strongBody"

    /** 任务本身的时间（不是提前量那一刻），提醒页用来显示「17:09」。 */
    const val EXTRA_DUE_AT = "strongDueAt"

    /** 优先级（high / medium / low / none）：提醒页标题上方那条色条按它取色。 */
    const val EXTRA_PRIORITY = "strongPriority"

    /** 优先级颜色的十六进制（#RRGGBB）：用户可以在外观里改，这里带的是改过之后的那一档。 */
    const val EXTRA_PRIORITY_COLOR = "strongPriorityColor"

    /**
     * 全屏强提醒专用渠道：独立于插件那套，属性能完全由我们决定。
     *
     * 渠道 id 后面缀 `_v2`：**通知渠道的震动/声音一旦创建就不能再改**（系统
     * 会保留用户在那页里做过的设置）。原来那条渠道里写死的是一段单频率的
     * 长震（`0,800,400,800`），想换成新节奏就只能另开一条渠道——名字和说明
     * 照旧，用户在系统设置里看到的还是「强提醒（锁屏全屏）」。
     */
    /** 强提醒渠道 id。权限页要读它的锁屏可见性，所以不能是 private。 */
    internal const val CHANNEL_ID = "reminders_strong_lock_v2"

    /** 上一版渠道：留着会被系统通知设置列成两个相近的名字，这里建新渠道时删掉。 */
    private const val OLD_CHANNEL_ID = "reminders_strong_lock"

    private const val CHANNEL_NAME = "强提醒（锁屏全屏）"
    private const val CHANNEL_DESC = "到点在锁屏上全屏弹出提醒，可以直接完成或稍后"

    private const val STORE = "remindsync_strong_alarms"

    /**
     * 渠道震动图案的兜底：短促三连 + 两下 + 一记长震。
     *
     * 必须和 Dart 侧默认档「渐强」的 `channelPattern` 完全一致（见
     * `lib/data/strong_vibration.dart`）：用户没在外观里选过时，原生用的就是
     * 这一串；选了「渐强」时 Dart 写进来的也是这一串。两边不一样的话，
     * 「没选过」和「选了渐强」会震出两种声音。
     */
    private val DEFAULT_CHANNEL_PATTERN =
        longArrayOf(0, 70, 80, 70, 80, 70, 260, 220, 120, 120, 240, 520, 420)

    /** shared_preferences 插件在 Android 上用的那个偏好文件。 */
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"

    /** Dart 侧写渠道图案用的 key（插件会再加一层 `flutter.` 前缀）。 */
    private const val CHANNEL_PATTERN_KEY = "strong_vibration_channel_pattern"

    /** 记「渠道现在用的是哪一串图案」的私有偏好文件。 */
    private const val CHANNEL_STORE = "remindsync_strong_channel"

    /**
     * [key] 只用来区分「同一个任务的第几条提醒」（提前 5 分钟、提前 10 分钟…），
     * [taskId] 才是打开全屏页要用的任务 id。
     */
    private fun pendingIntent(context: Context, key: String): PendingIntent {
        val intent = Intent(context, StrongReminderReceiver::class.java).apply {
            action = "app.remindsync.STRONG.$key"
            putExtra(EXTRA_KEY, key)
        }
        return PendingIntent.getBroadcast(
            context,
            key.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /** 通知 id 由 key 稳定算出：取消时不用再记一遍。 */
    fun notificationIdFor(key: String): Int {
        val id = key.hashCode() and 0x7FFFFFFF
        return if (id == 0) 1 else id
    }

    /**
     * 排一个到点直接拉起全屏提醒页的闹钟，并把内容记下来（重启后重排要用）。
     *
     * 返回 **true 表示真的排上了**：传进来的时刻已经过去时不排，返回 false。
     * 「稍后」靠这个返回值决定要不要告诉用户「已稍后 N 分钟」。
     */
    fun schedule(
        context: Context,
        taskId: String,
        atMillis: Long,
        key: String = taskId,
        title: String = "",
        body: String = "",
        dueAtMillis: Long = 0L,
        priority: String = "none",
        priorityColor: String = "",
    ): Boolean {
        if (atMillis <= System.currentTimeMillis()) return false
        if (taskId.isEmpty() || key.isEmpty()) return false
        remember(
            context, taskId, atMillis, key, title, body, dueAtMillis,
            priority, priorityColor,
        )
        setAlarm(context, atMillis, key)
        return true
    }

    private fun setAlarm(context: Context, atMillis: Long, key: String) {
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val pi = pendingIntent(context, key)
        val info = AlarmManager.AlarmClockInfo(atMillis, pi)
        try {
            alarm.setAlarmClock(info, pi)
        } catch (_: SecurityException) {
            // 没有精确闹钟权限：退回普通闹钟，晚几分钟总比不响好。
            alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pi)
        }
    }

    fun cancel(context: Context, taskId: String, key: String = taskId) {
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
        alarm?.cancel(pendingIntent(context, key))
        forget(context, key)
        // 通知可能已经发出来了（用户还没处理），取消任务时要一起收掉。
        runCatching {
            val manager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.cancel(notificationIdFor(key))
        }
    }

    /* ------------------------------------------------------------ 持久化 */

    private fun remember(
        context: Context,
        taskId: String,
        at: Long,
        key: String,
        title: String,
        body: String,
        dueAt: Long,
        priority: String,
        priorityColor: String,
    ) {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val array = JSONArray()
        runCatching {
            val old = JSONArray(prefs.getString("list", "[]"))
            for (i in 0 until old.length()) {
                val entry = old.optJSONObject(i) ?: continue
                if (entry.optString("key") == key) continue
                array.put(entry)
            }
        }
        array.put(
            JSONObject()
                .put("taskId", taskId)
                .put("at", at)
                .put("key", key)
                .put("title", title)
                .put("body", body)
                .put("due", dueAt)
                // 优先级和它的颜色一起记下来：闹钟响的时候 Dart 可能早就不在了，
                // 原生侧没法回头去问，只能用这一刻存下来的值。
                .put("priority", priority)
                .put("priorityColor", priorityColor),
        )
        prefs.edit().putString("list", array.toString()).apply()
    }

    /** 这一条已经响过了：从记录里删掉（只影响重启后的重排）。 */
    internal fun forget(context: Context, key: String) {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val array = JSONArray()
        runCatching {
            val old = JSONArray(prefs.getString("list", "[]"))
            for (i in 0 until old.length()) {
                val entry = old.optJSONObject(i) ?: continue
                if (entry.optString("key") == key) continue
                array.put(entry)
            }
        }
        prefs.edit().putString("list", array.toString()).apply()
    }

    internal fun recordFor(context: Context, key: String): JSONObject? {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val array = runCatching {
            JSONArray(prefs.getString("list", "[]"))
        }.getOrElse { return null }
        for (i in 0 until array.length()) {
            val entry = array.optJSONObject(i) ?: continue
            if (entry.optString("key") == key) return entry
        }
        return null
    }

    /** 开机 / 应用升级后把还没到点的强提醒重新排上。 */
    fun restore(context: Context) {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val array = runCatching {
            JSONArray(prefs.getString("list", "[]"))
        }.getOrElse { return }
        val now = System.currentTimeMillis()
        val keep = JSONArray()
        for (i in 0 until array.length()) {
            val entry = array.optJSONObject(i) ?: continue
            val at = entry.optLong("at")
            // 已经过去一分钟以上的就别再补了：提醒的意义是「到点」。
            if (at <= now - 60_000L) continue
            keep.put(entry)
            setAlarm(context, at, entry.optString("key"))
        }
        prefs.edit().putString("list", keep.toString()).apply()
    }

    /* ------------------------------------------------------------ 通知 */

    /**
     * 确保强提醒这条渠道在系统里登记着。
     *
     * 不是 private：权限页要跳到这一条的系统设置页改铃声，渠道还没建出来时
     * 得先把它建出来，跳过去才真的落在那一条上。
     */
    internal fun ensureChannel(context: Context): NotificationManager? {
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val soundUri: Uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            // 震动图案跟着用户在「外观」里选的「震动节奏」走（见下面的
            // channelVibrationPattern）。默认那一档和锁屏上那一页的强震动
            // 是同一套：短促三连 + 两下 + 一记长震。
            val pattern = channelVibrationPattern(context)
            val channel = NotificationChannel(
                CHANNEL_ID,
                CHANNEL_NAME,
                NotificationManager.IMPORTANCE_MAX,
            ).apply {
                description = CHANNEL_DESC
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                enableVibration(true)
                vibrationPattern = pattern
                setSound(
                    soundUri,
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                // 有「勿扰」访问权时，强提醒应该能穿透勿扰（和系统闹钟一样）。
                if (manager.isNotificationPolicyAccessGranted) {
                    setBypassDnd(true)
                }
            }
            // 旧版本用 Dart 侧建的 reminders_strong 渠道，现在强提醒统一走这条原生渠道；
            // 删掉旧的，免得系统通知设置里出现两个名字相近的「强提醒」。
            runCatching { manager.deleteNotificationChannel("reminders_strong") }
            // 上一版这条原生渠道写死了单频率的长震，渠道属性建好就不能再改，
            // 只能删掉重新建（id 换了 → 系统当成新渠道）。
            runCatching { manager.deleteNotificationChannel(OLD_CHANNEL_ID) }
            // 渠道属性同样改不了，所以用户换了「震动节奏」之后要删掉这条渠道
            // 重建，图案才会真的生效（id 不变，系统当成一条新渠道）。
            //
            // 只在**图案真的变了**时才重建：否则用户自己在系统通知设置里改过
            // 的铃声、震动力度会被我们反复抹掉。
            val wanted = pattern.joinToString(",")
            if (appliedChannelPattern(context) != wanted) {
                runCatching { manager.deleteNotificationChannel(CHANNEL_ID) }
                rememberAppliedChannelPattern(context, wanted)
            }
            manager.createNotificationChannel(channel)
        }
        return manager
    }

    /**
     * 通知渠道该用哪一串震动图案。
     *
     * 节奏的定义只有一份，在 Dart 侧（`lib/data/strong_vibration.dart`）：
     * 用户在「外观」里选好之后，Dart 把**扁平**的一串毫秒数写进
     * shared_preferences（key `strong_vibration_channel_pattern`，逗号分隔），
     * 这里照着读。
     *
     * 为什么不让原生自己按 id 去拼：那样节奏就有两份定义（Dart 一份、Kotlin
     * 一份），改了一处另一处就悄悄走偏——用户选的那一档和真正响的那一档会
     * 不是一回事。原生只负责读，不负责定义。
     *
     * shared_preferences 插件在 Android 上把每一项都写进
     * `FlutterSharedPreferences` 这个文件，并且给 key 加 `flutter.` 前缀。
     *
     * 读不到（用户还没在外观里选过）就退回 [DEFAULT_CHANNEL_PATTERN]——
     * 它和 Dart 侧默认档「渐强」一致，两边不会震出两种声音。
     */
    private fun channelVibrationPattern(context: Context): LongArray {
        val stored = runCatching {
            context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
                .getString("flutter.$CHANNEL_PATTERN_KEY", null)
        }.getOrNull()
        val values = stored?.split(",")?.mapNotNull { it.trim().toLongOrNull() }
        if (values != null && values.size >= 2) return values.toLongArray()
        return DEFAULT_CHANNEL_PATTERN
    }

    /** 渠道现在用的是哪一串图案（记在私有偏好里）。 */
    private fun appliedChannelPattern(context: Context): String? = runCatching {
        context.getSharedPreferences(CHANNEL_STORE, Context.MODE_PRIVATE)
            .getString("applied_pattern", null)
    }.getOrNull()

    private fun rememberAppliedChannelPattern(context: Context, value: String) {
        runCatching {
            context.getSharedPreferences(CHANNEL_STORE, Context.MODE_PRIVATE)
                .edit().putString("applied_pattern", value).apply()
        }
    }

    /** 把 `#RRGGBB` 解析成颜色；不是合法颜色就返回 null（通知里就不设颜色）。 */
    private fun parseColor(hex: String): Int? {
        val text = hex.trim()
        if (!text.startsWith("#") || text.length != 7) return null
        return runCatching { Color.parseColor(text) }.getOrNull()
    }

    /** 发一条**原生全屏 Intent 通知**：锁屏上弹出的只有提醒页，不是整个应用。 */
    internal fun notifyStrong(
        context: Context,
        taskId: String,
        key: String,
        title: String,
        body: String,
        dueAt: Long,
        priority: String,
        priorityColor: String,
    ) {
        val manager = ensureChannel(context) ?: return
        val notificationId = notificationIdFor(key)
        val color = parseColor(priorityColor)

        val fullScreen = PendingIntent.getActivity(
            context,
            notificationId,
            StrongReminderFlutterActivity.intent(
                context, taskId, key, title, body, dueAt, priority, priorityColor,
            ),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        // 点通知**只把应用打开**，不再顺手弹一次强提醒页。
        //
        // 以前这里带着任务 id：用户点一下通知 → MainActivity 读到 id → Dart
        // 侧再弹一次全屏提醒页。用户看到的现象就是「点完通知，应用里又冒出
        // 一整页强提醒，还得再处理一次」。到点那一下本来就该弹的已经弹过了，
        // 点通知只是「我要进应用看看」，所以这里不带任何 id。
        val openApp = Intent(context, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val content = PendingIntent.getActivity(
            context,
            notificationId + 1,
            openApp,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setContentTitle(title.ifEmpty { "强提醒" })
            .setContentText(body)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
            .setAutoCancel(true)
            .setContentIntent(content)
            .setFullScreenIntent(fullScreen, true)
        // 通知本体也带上优先级颜色：Android 8+ 用它给通知的图标染色，
        // 锁屏上一眼就能分出「高 / 中 / 低」。
        if (color != null) {
            builder.setColor(color)
        }
        // 「穿透勿扰」在 Android 8+ 是**渠道**属性（见 ensureChannel 里的
        // setBypassDnd），NotificationCompat 上没有对应的 setter；通知本身
        // 的重要性、类别和可见性已经按系统闹钟那一档设置了。
        try {
            manager.notify(notificationId, builder.build())
        } catch (_: SecurityException) {
            // 没有通知权限：安静失败，别把应用带走。
        }
    }

    /** 设置页的「测试强提醒」：立刻发一条同样的全屏通知。 */
    fun showTest(context: Context, title: String, body: String) {
        val now = System.currentTimeMillis()
        notifyStrong(
            context, "test-strong", "test-strong-$now", title, body, now,
            "none", "",
        )
        // 测试时应用就在前台，全屏通知在 Android 14+ 需要额外授权，系统常常
        // 只给一条普通通知。这里直接把原生全屏提醒页拉起来，保证测试一定看得到
        // 全屏效果；真实到点提醒仍走上面的全屏通知 + 闹钟链路。
        try {
            context.startActivity(
                StrongReminderFlutterActivity.intent(
                    context,
                    "test-strong",
                    "test-strong-$now",
                    title,
                    body,
                    now,
                    "none",
                    "",
                ),
            )
        } catch (_: Exception) {
            // 个别 ROM 禁止从后台直接启动 Activity；通知链路还在。
        }
    }

    /** 是否拿到了「显示在其他应用上层」：没有它，后台直接拉起页面会被系统拦下。 */
    fun canDrawOverlays(context: Context): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Settings.canDrawOverlays(context)
        } else {
            true
        }

    /** 打开系统的悬浮窗授权页。 */
    fun requestOverlay(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val intent = Intent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            Uri.parse("package:${context.packageName}"),
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
        } catch (_: Exception) {
            // 个别 ROM 没有这一页：什么都不做，用户自己去设置里找。
        }
    }
}

/** 到点：发全屏通知（锁屏上会直接弹出 [StrongReminderFlutterActivity]）。 */
class StrongReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val key = intent.getStringExtra(StrongAlarm.EXTRA_KEY)
            ?: intent.action?.removePrefix("app.remindsync.STRONG.")
            ?: return
        val record = StrongAlarm.recordFor(context, key)
        val taskId = record?.optString("taskId") ?: intent.getStringExtra(StrongAlarm.EXTRA_TASK_ID) ?: return
        val title = record?.optString("title").orEmpty()
        val body = record?.optString("body").orEmpty()
        val dueAt = record?.optLong("due") ?: 0L
        // 优先级和颜色：记在排闹钟那一刻的值。响的时候 Dart 可能早就不在了，
        // 原生侧没法回头去问，只能用存下来的这份。
        val priority = record?.optString("priority").orEmpty().ifEmpty { "none" }
        val priorityColor = record?.optString("priorityColor").orEmpty()

        // 这是「到点」那一条：先从待重排记录里删掉，再发通知。
        StrongAlarm.forget(context, key)
        StrongAlarm.notifyStrong(
            context, taskId, key, title, body, dueAt, priority, priorityColor,
        )
        // 解锁状态下全屏 Intent 会被系统降级成横幅，所以这时直接拉起页面，
        // 保证「到点就看见」。锁屏时交给通知的全屏 Intent，避免重复启动。
        val keyguard =
            context.getSystemService(Context.KEYGUARD_SERVICE) as? android.app.KeyguardManager
        if (keyguard?.isKeyguardLocked != true) {
            try {
                context.startActivity(
                    StrongReminderFlutterActivity.intent(
                        context,
                        taskId,
                        key,
                        title,
                        body,
                        dueAt,
                        priority,
                        priorityColor,
                    ).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    },
                )
            } catch (_: Exception) {
                // 没有悬浮窗权限时后台启动会被拦下：通知还在，用户点一下也能到。
            }
        }
    }
}
