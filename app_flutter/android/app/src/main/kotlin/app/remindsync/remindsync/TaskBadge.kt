package app.remindsync.remindsync

import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.util.Log

/**
 * 桌面图标角标：今天还有多少条逾期的任务。
 *
 * **只写启动器自己的角标接口**（[ShortcutBadgerCompat]：小米、OPPO、vivo、
 * 华为/荣耀、三星、Sony、HTC、ADW、Apex、Nova、华硕）。写成功，用户只在图标
 * 右上角看到数字；写失败（桌面不在这份名单里，或者 ROM 改了接口）就什么都
 * 不显示，只记一行日志——**绝不会回退到通知**，通知栏里不会多出任何条目。
 *
 * 旧版本（1.85.18 及以前）在启动器不支持时会发一条 `badge_only` 通知来挂
 * 数字。升级上来的用户通知栏里可能还留着它，所以启动时用 [cleanupLegacy]
 * 撤掉那条通知、删掉那个渠道；之后代码里再也没有任何 `notify(...)`。
 *
 * 数字 = 今日逾期条数，0 也要写 0（把旧的数字清掉）。
 */
object TaskBadge {

    /** 与 Dart 侧 `TaskBadge.channel` 逐字一致。 */
    const val CHANNEL = "app.remindsync/badge"

    private const val TAG = "TaskBadge"

    /**
     * 旧版本那条角标通知的固定 id。
     *
     * 只用于升级后的清理，**不再发**——这个常量不会再传给任何 notify。
     */
    private const val LEGACY_NOTIFICATION_ID = 0x0BAD6

    /** 旧版本的通知渠道 id。启动时删掉它，通知设置里不会再看到「桌面角标」。 */
    private const val LEGACY_CHANNEL_ID = "badge_only"

    /**
     * 更新角标。
     *
     * @param count 今日逾期条数；0 或负数都按 0 写（即清除）。
     */
    fun update(context: Context, count: Int) {
        val value = count.coerceAtLeast(0)
        // ShortcutBadgerCompat 内部已经兜住异常并返回 false；这里再包一层是
        // 为了防止以后改实现时漏掉某条路径把应用弄崩。
        val applied = runCatching {
            ShortcutBadgerCompat.setBadge(context, value)
        }.getOrDefault(false)

        if (!applied) {
            // 桌面不支持：什么都不做（不发通知、不留占位），只记日志。
            Log.d(TAG, "launcher does not support badges; nothing shown (count=$value)")
        }
    }

    /** 清除角标；等价于写 0。 */
    fun clear(context: Context) = update(context, 0)

    /**
     * 清掉旧版本留下的角标通知与通知渠道。
     *
     * 由 `MainActivity.onCreate` 在每次启动时调用一次。两步都包在 runCatching
     * 里：个别 ROM 的 NotificationManager 在渠道不存在时会抛，启动流程不能
     * 因此受影响。
     */
    fun cleanupLegacy(context: Context) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return
        runCatching {
            manager.cancel(LEGACY_NOTIFICATION_ID)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.deleteNotificationChannel(LEGACY_CHANNEL_ID)
            }
        }.onFailure {
            Log.d(TAG, "legacy badge cleanup failed: $it")
        }
    }
}
