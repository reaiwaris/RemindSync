package app.remindsync.remindsync

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

/**
 * 桌面图标角标：今天还有多少条逾期的任务。
 *
 * 两条路径，**先私有接口，后通知**：
 *
 *  1. [ShortcutBadgerCompat]：直接写启动器的角标（小米、OPPO、vivo、华为/荣耀、
 *     三星、Sony、HTC、ADW、Apex、Nova…）。写成功就结束——**不发通知**，
 *     通知栏干干净净，用户只在图标右上角看到数字。
 *  2. 上面失败（桌面不在支持列表里，或者 ROM 改了接口）才回退到标准通知角标：
 *     建一条低优先级通知渠道 `badge_only`，用 `setNumber(count)` +
 *     `setShowBadge(true)` 让系统去画点/数字。
 *
 * 回退通知也不常驻：发出去 3 秒后自动 `cancel`（角标数字已经写进启动器就不会
 * 掉）。只有少数「通知一没、角标就掉」的 ROM 才保留这条通知，用
 * [MANUFACTURERS_KEEPING_NOTIFICATION] 按厂商判断。
 *
 * 三条约束，和用户的要求一一对应：
 *
 *  1. 支持的桌面只有图标角标，通知栏没有多出来的条目；
 *  2. 不支持的桌面才出现标准通知（这是唯一的回退路径）；
 *  3. `count <= 0` 时清除角标，并撤掉可能存在的回退通知。
 */
object TaskBadge {

    /** 与 Dart 侧 `TaskBadge.channel` 逐字一致。 */
    const val CHANNEL = "app.remindsync/badge"

    /** 渠道 id：只给角标用，和任务提醒、强提醒的渠道分开。 */
    private const val CHANNEL_ID = "badge_only"

    /** 固定通知 id：同一条通知反复更新，不会在通知栏里堆一列。 */
    private const val NOTIFICATION_ID = 0x0BAD6

    /** 回退通知在通知栏里停留多久（毫秒）。 */
    private const val CANCEL_NOTIFICATION_DELAY_MS = 3_000L

    private val handler = Handler(Looper.getMainLooper())

    /** 当前排着的「3 秒后撤通知」任务；下一次更新 / 清除时先取消它。 */
    private var scheduledCancel: Runnable? = null

    /** 这些厂商的 ROM 可能依赖通知存活来维持角标，回退通知不自动撤。 */
    private val MANUFACTURERS_KEEPING_NOTIFICATION = setOf(
        "xiaomi", "redmi", "poco",
        "oppo", "realme", "oneplus",
        "vivo", "iqoo",
        "huawei", "honor",
        "samsung", "sony", "htc",
        "meizu", "asus", "lenovo",
    )

    /**
     * 更新角标。
     *
     * @param count 今日逾期条数；0 或负数表示撤掉角标。
     */
    fun update(context: Context, count: Int) {
        if (count <= 0) {
            clear(context)
            return
        }

        val applied = ShortcutBadgerCompat.setBadge(context, count)
        if (applied) {
            // 以前版本留下的那条角标通知要撤掉，否则升级后通知栏还挂着一条。
            cancelNotification(context)
            return
        }

        showFallbackNotification(context, count)
    }

    /** 清除角标 + 撤掉回退通知。 */
    fun clear(context: Context) {
        runCatching { ShortcutBadgerCompat.setBadge(context, 0) }
        cancelNotification(context)
    }

    private fun showFallbackNotification(context: Context, count: Int) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return
        ensureChannel(context, manager)
        val keepAlive = shouldKeepNotificationAlive()

        val appName = context.applicationInfo
            .loadLabel(context.packageManager)
            .toString()
        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            // 小图标必须存在，否则部分系统直接丢掉这条通知，角标也就没了。
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setContentTitle(appName)
            .setContentText(context.getString(R.string.badge_overdue, count))
            // 角标数字：这是这条通知存在的唯一目的。
            .setNumber(count)
            .setBadgeIconType(NotificationCompat.BADGE_ICON_SMALL)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)

        if (keepAlive) {
            builder.setOngoing(true)
        } else {
            builder.setAutoCancel(true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                builder.setTimeoutAfter(CANCEL_NOTIFICATION_DELAY_MS)
            }
        }

        try {
            NotificationManagerCompat.from(context)
                .notify(NOTIFICATION_ID, builder.build())
        } catch (_: SecurityException) {
            // Android 13+ 没给通知权限：角标显示不了，但不该影响任务本身。
            return
        } catch (_: Exception) {
            // 个别 ROM 不允许这条通知：同样静默失败。
            return
        }

        cancelScheduledNotification()
        if (!keepAlive) {
            // 用 application context 排队：Activity 销毁后这条任务也要能跑。
            val appContext = context.applicationContext
            val task = Runnable {
                val notificationManager = appContext.getSystemService(
                    Context.NOTIFICATION_SERVICE,
                ) as? NotificationManager
                runCatching { notificationManager?.cancel(NOTIFICATION_ID) }
            }
            scheduledCancel = task
            handler.postDelayed(task, CANCEL_NOTIFICATION_DELAY_MS)
        }
    }

    private fun shouldKeepNotificationAlive(): Boolean {
        val manufacturer = runCatching {
            Build.MANUFACTURER.lowercase()
        }.getOrDefault("")
        return MANUFACTURERS_KEEPING_NOTIFICATION.any {
            manufacturer.contains(it)
        }
    }

    /**
     * 建（或修正）角标渠道。
     *
     * 每次更新都调一次是故意的：用户可能在系统设置里把渠道关掉过，或者从旧
     * 版本升级上来时渠道还不存在。`createNotificationChannel` 对同名渠道是
     * 幂等的；但如果用户手动改过设置，系统的用户设置优先，这是对的行为。
     */
    private fun ensureChannel(context: Context, manager: NotificationManager) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val name = context.getString(R.string.badge_channel)
        val channel = NotificationChannel(
            CHANNEL_ID,
            name,
            NotificationManager.IMPORTANCE_MIN,
        ).apply {
            description = context.getString(R.string.badge_channel_description)
            setShowBadge(true)
            setSound(null, null)
            enableVibration(false)
            enableLights(false)
            setLockscreenVisibility(NotificationCompat.VISIBILITY_SECRET)
        }
        runCatching { manager.createNotificationChannel(channel) }
    }

    private fun cancelNotification(context: Context) {
        cancelScheduledNotification()
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager
        runCatching { manager?.cancel(NOTIFICATION_ID) }
    }

    private fun cancelScheduledNotification() {
        scheduledCancel?.let { handler.removeCallbacks(it) }
        scheduledCancel = null
    }
}
