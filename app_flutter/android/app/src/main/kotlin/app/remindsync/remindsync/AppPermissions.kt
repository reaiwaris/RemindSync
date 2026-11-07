package app.remindsync.remindsync

import android.app.Activity
import android.app.AlarmManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings

/**
 * 「权限」页在原生侧的那一半：查状态 + 打开对应的系统设置页。
 *
 * 六项权限分成两类：
 *
 *  * **查得到**（用官方 API，实时读）：通知、精确闹钟、全屏通知、悬浮窗、
 *    忽略电池优化。以前这些状态在设置页里是写死的 `true`，用户明明关掉了通知
 *    还显示「已允许」——查不到就别显示，比显示错了强。
 *  * **查不到**：自启动。各 ROM 的「自启动管理」没有统一的 API（也没有统一的
 *    intent），所以状态返回 `null`，界面写「需手动确认」，点击只给一句提示。
 *
 * 所有 Intent 都做了兜底：某些 ROM 上对应的系统页面并不存在（或者被裁掉了），
 * `startActivity` 会抛 `ActivityNotFoundException`；这时退回应用详情页，
 * 再不行就返回 false，由 Dart 侧弹一句 toast。
 */
object AppPermissions {

    /** 与 Dart 侧 `PermissionBridge.channel` 逐字一致。 */
    const val CHANNEL = "app.remindsync/permissions"

    private const val NOTIFICATIONS = "notifications"
    private const val EXACT_ALARM = "exactAlarm"
    private const val FULL_SCREEN_INTENT = "fullScreenIntent"
    private const val OVERLAY = "overlay"
    private const val BATTERY = "battery"
    private const val AUTOSTART = "autostart"

    /**
     * 六项权限的当前状态。
     *
     * `true` = 已开启，`false` = 没开，`null` = 查不到（自启动）。
     */
    fun statuses(context: Context): Map<String, Boolean?> = mapOf(
        NOTIFICATIONS to notificationsEnabled(context),
        EXACT_ALARM to canScheduleExactAlarms(context),
        FULL_SCREEN_INTENT to canUseFullScreenIntent(context),
        OVERLAY to Settings.canDrawOverlays(context),
        BATTERY to ignoringBatteryOptimizations(context),
        // 自启动：没有任何官方接口能读。不要猜一个 false 冒充答案。
        AUTOSTART to null,
    )

    /**
     * 打开某一项对应的系统设置页。
     *
     * 返回 true = 已经跳过去了；false = 打不开（调用方给 toast 兜底）。
     */
    fun open(activity: Activity, key: String): Boolean {
        val packageUri = Uri.parse("package:${activity.packageName}")
        val intent = when (key) {
            NOTIFICATIONS -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)

            // Android 12+ 才有「允许精确闹钟」这一页。老系统上不存在这个问题
            // （精确闹钟一直可用），退到应用详情页让用户自己找。
            EXACT_ALARM -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).setData(packageUri)
            } else {
                appDetails(activity)
            }

            // Android 14+ 单独一道「全屏通知」许可。
            FULL_SCREEN_INTENT ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT)
                        .setData(packageUri)
                } else {
                    appDetails(activity)
                }

            OVERLAY -> Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION)
                .setData(packageUri)

            // 直接问系统「别优化我」。少数 ROM 把这一页藏了，兜底会退到应用详情页。
            BATTERY -> Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                .setData(packageUri)

            // 自启动没有统一的页面：不同 ROM 的类名各不相同，逐个试一遍既不可靠
            // 又会带用户去奇怪的地方。这里如实返回 false，界面给一句
            // 「在系统设置 → 应用 → 自启动里打开」。
            AUTOSTART -> return false

            else -> return false
        }
        return launch(activity, intent)
    }

    /** 起一个系统设置页；页面不存在时退回应用详情页。 */
    private fun launch(activity: Activity, intent: Intent): Boolean {
        return try {
            activity.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: Exception) {
            try {
                activity.startActivity(
                    appDetails(activity).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun appDetails(activity: Activity): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
            .setData(Uri.parse("package:${activity.packageName}"))

    /** 通知总开关（含 Android 13 的运行时权限结果）。 */
    private fun notificationsEnabled(context: Context): Boolean {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            manager.areNotificationsEnabled()
        } else {
            true
        }
    }

    /** Android 12+ 的「精确闹钟」许可；老系统上一直是允许的。 */
    private fun canScheduleExactAlarms(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        val manager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return false
        return manager.canScheduleExactAlarms()
    }

    /** Android 14+ 的「全屏通知」许可；老系统上一直是允许的。 */
    private fun canUseFullScreenIntent(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return true
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return false
        return manager.canUseFullScreenIntent()
    }

    /** 本应用在不在电池优化白名单里。 */
    private fun ignoringBatteryOptimizations(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val power = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            ?: return false
        return power.isIgnoringBatteryOptimizations(context.packageName)
    }
}
