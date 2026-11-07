package app.remindsync.remindsync

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.Activity
import android.app.AlarmManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.accessibility.AccessibilityManager

/**
 * 「权限」页在原生侧的那一半：查状态 + 打开对应的系统设置页。
 *
 * 一共九项，分成三类：
 *
 *  * **查得到**（用官方 API，实时读）：通知、精确闹钟、全屏通知、悬浮窗、
 *    忽略电池优化、无障碍服务。以前这些状态在设置页里是写死的 `true`，
 *    用户明明关掉了通知还显示「已允许」——查不到就别显示，比显示错了强。
 *  * **部分查得到**：完全后台行为。只有「已在电池优化白名单里」这一个可读
 *    状态——在白名单里就说明没有任何 ROM 会再限制它，返回 true；不在白名单
 *    时既可能是没开、也可能是这台 ROM 没有这一档，如实返回 null。
 *  * **查不到**：后台锁定（任务列表下拉锁定，纯 ROM 手势）、自启动（各 ROM 的
 *    自启动管理没有统一 API，也没有统一 intent）。状态返回 `null`，界面写
 *    「需手动确认」，点击给一句提示。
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
    private const val BACKGROUND_UNRESTRICTED = "backgroundUnrestricted"
    private const val BACKGROUND_LOCK = "backgroundLock"
    private const val ACCESSIBILITY = "accessibility"
    private const val AUTOSTART = "autostart"

    /**
     * 九项权限的当前状态，顺序与 Dart 侧 `PermissionBridge.all` 一致。
     *
     * `true` = 已开启，`false` = 没开，`null` = 查不到。
     */
    fun statuses(context: Context): Map<String, Boolean?> = mapOf(
        NOTIFICATIONS to notificationsEnabled(context),
        EXACT_ALARM to canScheduleExactAlarms(context),
        FULL_SCREEN_INTENT to canUseFullScreenIntent(context),
        OVERLAY to Settings.canDrawOverlays(context),
        BATTERY to ignoringBatteryOptimizations(context),
        BACKGROUND_UNRESTRICTED to backgroundUnrestricted(context),
        // 后台锁定：任务列表里下拉锁定，各 ROM 的入口和状态都不一样，读不到。
        BACKGROUND_LOCK to null,
        ACCESSIBILITY to accessibilityEnabled(context),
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

            // 完全后台行为：部分 ROM 的「无限制」在电池优化列表的更深处。
            // 先打开电池优化总列表，用户在那里点「不优化」；列表页不存在时
            // 退到应用详情页（应用 → 电池）。
            BACKGROUND_UNRESTRICTED -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)

            // 后台锁定没有系统页面（是任务列表里的手势），如实返回 false。
            BACKGROUND_LOCK -> return false

            ACCESSIBILITY -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }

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

    /**
     * 「完全后台行为」：部分 ROM 在「应用 → 电池」里才有「无限制」这一档。
     *
     * 系统里唯一可读的信号是「在不在电池优化白名单」：在白名单 = 系统已经不
     * 限制它了，返回 true；不在白名单时无法区分「没开」和「这台 ROM 没有这一
     * 档」，返回 null（界面写「需手动确认」），不猜。
     */
    private fun backgroundUnrestricted(context: Context): Boolean? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        val power = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            ?: return null
        return if (power.isIgnoringBatteryOptimizations(context.packageName)) true else null
    }

    /**
     * 本应用的无障碍服务有没有被系统启用。
     *
     * 用 [AccessibilityManager.getEnabledAccessibilityServiceList] 问系统，而不是
     * 去解析 `Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES` 那个冒号分隔的字符串
     * ——后者在不同 ROM 上格式并不统一（组件名大小写、后缀不同），会误判成「没开」。
     */
    fun accessibilityEnabled(context: Context): Boolean {
        val manager = context.getSystemService(Context.ACCESSIBILITY_SERVICE)
            as? AccessibilityManager ?: return false
        if (!manager.isEnabled) return false
        val services = manager.getEnabledAccessibilityServiceList(
            AccessibilityServiceInfo.FEEDBACK_ALL_MASK,
        ) ?: return false
        for (info in services) {
            val serviceInfo = info.resolveInfo?.serviceInfo ?: continue
            if (serviceInfo.packageName == context.packageName) return true
        }
        return false
    }
}
