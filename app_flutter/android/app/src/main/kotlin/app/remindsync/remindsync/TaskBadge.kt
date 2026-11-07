package app.remindsync.remindsync

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

/**
 * 桌面图标角标：今天还有多少条逾期的任务。
 *
 * 做法和 ShortcutBadger 是一类，但不需要第三方库：建一条**静默、最低优先级**
 * 的通知渠道 `badge_only`，再发一条常驻通知，把数字放在 `setNumber(count)` 上。
 * 支持角标的桌面启动器会把 [NotificationCompat.Builder.setNumber] 显示成图标
 * 右下角的数字（部分启动器只显示一个小圆点，部分 ROM 完全忽略）。
 *
 * 三条约束，和用户的要求一一对应：
 *
 *  1. `IMPORTANCE_MIN` + `setSilent(true)` + 渠道关掉声音/震动：不打扰人；
 *  2. `setShowBadge(true)`：系统才允许启动器去读这个数字；
 *  3. `count <= 0` 时直接 `cancel`：没有逾期就不该在桌面上留一个角标。
 *
 * 通知本身不需要用户点开，所以没有 contentIntent；它在通知栏里是收起的
 * 一条低优先级通知，正常使用几乎看不到。
 */
object TaskBadge {

    /** 与 Dart 侧 `TaskBadge.channel` 逐字一致。 */
    const val CHANNEL = "app.remindsync/badge"

    /** 渠道 id：只给角标用，和任务提醒、强提醒的渠道分开。 */
    private const val CHANNEL_ID = "badge_only"

    /** 固定通知 id：同一条通知反复更新，不会在通知栏里堆一列。 */
    private const val NOTIFICATION_ID = 0x0BAD6

    /**
     * 更新角标。
     *
     * @param count 今日逾期条数；0 或负数表示撤掉角标通知。
     */
    fun update(context: Context, count: Int) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return
        if (count <= 0) {
            runCatching { manager.cancel(NOTIFICATION_ID) }
            return
        }
        ensureChannel(context, manager)
        val appName = context.applicationInfo
            .loadLabel(context.packageManager)
            .toString()
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            // 小图标必须存在，否则部分系统直接丢掉这条通知，角标也就没了。
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setContentTitle(appName)
            .setContentText(context.getString(R.string.badge_overdue, count))
            // 角标数字：这是整条通知存在的唯一目的。
            .setNumber(count)
            .setBadgeIconType(NotificationCompat.BADGE_ICON_SMALL)
            // 静默、低优先级、常驻：不响、不震、不亮屏，也不被划掉。
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setShowWhen(false)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .build()
        try {
            NotificationManagerCompat.from(context)
                .notify(NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // Android 13+ 没给通知权限：角标显示不了，但不该影响任务本身。
        } catch (_: Exception) {
            // 个别 ROM 不允许常驻通知：同样静默失败。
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
}
