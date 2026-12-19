package app.remindsync.remindsync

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
import androidx.core.app.NotificationManagerCompat

/**
 * 锁屏清单：一张**系统通知卡片**。
 *
 * 为啥不再是 Activity？
 *
 * 以前用 `showWhenLocked` 的页面盖在锁屏上，虽然透明，但它确实是一个新页面：
 * 用户要先把它收起才能操作锁屏，视觉上也不是锁屏本身的一部分。现在改成通知：
 * 系统把它放进锁屏通知层，时钟、解锁手势、其它通知都照常；卡片只是锁屏上的
 * 一条通知，不需要“关掉”。
 *
 * 通知内容用自定义 RemoteViews，圆角和底色由 [LockCardNotifier] 的偏好决定；
 * 最多五行，点一下整条通知进应用。系统负责位置和滚动，应用不抢锁屏。
 */
object LockCardNotification {

    private const val CHANNEL_ID = "lock_card_list_v2"
    private const val CHANNEL_NAME = "锁屏清单"
    private const val NOTIFICATION_ID = 20260903

    /** 旧版本的「常驻服务」通知和通知方案渠道，升级后顺手清掉。 */
    private const val OLD_SERVICE_NOTIFICATION_ID = 20260902
    private const val OLD_SERVICE_CHANNEL = "lock_card_service"
    private const val OLD_LEGACY_CHANNEL = "remindsync_lock_card"

    private val INK_LIGHT = Color.parseColor("#151515")
    private val INK_DARK = Color.parseColor("#F2F2F2")
    private val INK2_LIGHT = Color.parseColor("#6B6B6B")
    private val INK2_DARK = Color.parseColor("#B5B5B5")
    private val ACCENT = Color.parseColor("#F0A020")

    /** 挂上 / 刷新锁屏清单；没有内容就收起。 */
    fun show(context: Context, rows: List<LockCardNotifier.CardRow>) {
        if (rows.isEmpty()) {
            cancel(context)
            return
        }
        ensureChannel(context)
        val style = LockCardNotifier.styleOf(context)
        val appDark = LockCardNotifier.isDarkStyle(context)
        val dark = when (style) {
            "light" -> false
            "dark" -> true
            else -> appDark
        }
        val ink = if (dark) INK_DARK else INK_LIGHT
        val ink2 = if (dark) INK2_DARK else INK2_LIGHT

        val views = RemoteViews(context.packageName, R.layout.lock_card)
        views.setInt(
            R.id.lock_root,
            "setBackgroundResource",
            backgroundRes(context, style, appDark, LockCardNotifier.radiusOf(context)),
        )
        bind(views, rows, ink, ink2)

        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val title = LockCardNotifier.titleOf(context)
        views.setTextViewText(R.id.lock_title, title)
        views.setTextColor(R.id.lock_title, ink2)
        val fallback = rows.joinToString(" · ") { it.title }.take(120)
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setContentTitle(title)
            .setContentText(fallback)
            .setCustomContentView(views)
            .setCustomBigContentView(views)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setShowWhen(false)
            .setWhen(0L)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setCategory(NotificationCompat.CATEGORY_EVENT)
            .setLocalOnly(true)
            .setAutoCancel(false)
            .build()

        val manager = NotificationManagerCompat.from(context)
        val posted = runCatching {
            manager.cancel(OLD_SERVICE_NOTIFICATION_ID)
            manager.notify(NOTIFICATION_ID, notification)
        }.isSuccess
        // 极少数 ROM 会对自定义 RemoteViews 严格校验；失败时退回到普通通知，
        // 至少让锁屏上看到清单，而不是「什么都没有」。
        if (!posted) {
            val lines = rows.joinToString("\n") { "• ${it.title}  ${it.time}" }
            val plain = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_reminder)
                .setContentTitle(title)
                .setContentText(rows.first().title)
                .setStyle(NotificationCompat.BigTextStyle().bigText(lines))
                .setContentIntent(open)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setShowWhen(false)
                .setWhen(0L)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setCategory(NotificationCompat.CATEGORY_EVENT)
                .setLocalOnly(true)
                .setAutoCancel(false)
                .build()
            runCatching { manager.notify(NOTIFICATION_ID, plain) }
        }
    }

    /** 收起列表；关掉开关、没有待办、或会员到期时调用。 */
    fun cancel(context: Context) {
        runCatching {
            val manager = NotificationManagerCompat.from(context)
            manager.cancel(NOTIFICATION_ID)
            manager.cancel(OLD_SERVICE_NOTIFICATION_ID)
        }
    }

    /** 启动时把旧版本留下的前台服务通知 / 渠道清掉。 */
    fun deleteLegacyChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        runCatching {
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            manager.deleteNotificationChannel(OLD_SERVICE_CHANNEL)
            manager.deleteNotificationChannel(OLD_LEGACY_CHANNEL)
            // 1.86.69 的锁屏渠道是 LOW；低优先级在部分 ROM 的锁屏上会被折叠/隐藏。
            manager.deleteNotificationChannel("lock_card_list")
        }
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "在锁屏通知里显示接下来要做的待办"
            lockscreenVisibility = NotificationCompat.VISIBILITY_PUBLIC
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun bind(
        views: RemoteViews,
        rows: List<LockCardNotifier.CardRow>,
        ink: Int,
        ink2: Int,
    ) {
        val rowsIds = intArrayOf(
            R.id.lock_row1, R.id.lock_row2, R.id.lock_row3, R.id.lock_row4, R.id.lock_row5,
        )
        val bars = intArrayOf(
            R.id.lock1_bar, R.id.lock2_bar, R.id.lock3_bar, R.id.lock4_bar, R.id.lock5_bar,
        )
        val titles = intArrayOf(
            R.id.lock1_title, R.id.lock2_title, R.id.lock3_title, R.id.lock4_title, R.id.lock5_title,
        )
        val times = intArrayOf(
            R.id.lock1_time, R.id.lock2_time, R.id.lock3_time, R.id.lock4_time, R.id.lock5_time,
        )
        for (index in rowsIds.indices) {
            val row = rows.getOrNull(index)
            if (row == null) {
                views.setViewVisibility(rowsIds[index], View.GONE)
                continue
            }
            views.setViewVisibility(rowsIds[index], View.VISIBLE)
            val titleColor = if (row.highlight) ACCENT else ink
            val timeColor = if (row.highlight) ACCENT else ink2
            views.setTextViewText(titles[index], row.title)
            views.setTextColor(titles[index], titleColor)
            views.setTextViewText(times[index], row.time)
            views.setTextColor(times[index], timeColor)
            // RemoteViews 里拿不到 ImageView：用 setInt 调 setColorFilter 给色胶囊染色。
            views.setInt(bars[index], "setColorFilter", row.barColor)
        }
    }

    private fun backgroundRes(
        context: Context,
        style: String,
        appDark: Boolean,
        radius: Int,
    ): Int {
        val dark = when (style) {
            "light" -> false
            "dark" -> true
            else -> appDark
        }
        val base = when (style) {
            "none" -> "lock_card_bg_none"
            "glass" -> if (dark) "lock_card_bg_glass_dark" else "lock_card_bg_glass_light"
            "light" -> "lock_card_bg_follow_light"
            "dark" -> "lock_card_bg_follow_dark"
            else -> if (dark) "lock_card_bg_follow_dark" else "lock_card_bg_follow_light"
        }
        val suffix = when (radius) {
            14 -> "_r14"
            30 -> "_r30"
            else -> ""
        }
        val resources = context.resources
        var id = resources.getIdentifier(base + suffix, "drawable", context.packageName)
        if (id == 0) id = resources.getIdentifier(base, "drawable", context.packageName)
        return id
    }
}
