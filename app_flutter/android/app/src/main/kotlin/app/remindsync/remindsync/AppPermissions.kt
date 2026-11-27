package app.remindsync.remindsync

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.Activity
import android.app.AlarmManager
import android.app.Notification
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
 * 一共十一项，分成三类：
 *
 *  * **查得到**（用官方 API，实时读）：通知、精确闹钟、发送全屏通知、锁屏显示、
 *    悬浮窗、忽略电池优化、无障碍服务。以前这些状态在设置页里
 *    是写死的 `true`，用户明明关掉了通知还显示「已允许」——查不到就别显示，
 *    比显示错了强。
 *  * **部分查得到**：完全后台行为。只有「已在电池优化白名单里」这一个可读
 *    状态——在白名单里就说明没有任何 ROM 会再限制它，返回 true；不在白名单
 *    时既可能是没开、也可能是这台 ROM 没有这一档，如实返回 null。
 *  * **查不到**：后台弹出界面（MIUI / ColorOS 各自私有的权限编辑页，没有公开
 *    接口）、后台锁定（任务列表下拉锁定，纯桌面手势）、自启动（各 ROM 的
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
    private const val LOCK_SCREEN = "lockScreen"
    private const val OVERLAY = "overlay"
    private const val BACKGROUND_POPUP = "backgroundPopup"
    private const val BATTERY = "battery"
    private const val BACKGROUND_UNRESTRICTED = "backgroundUnrestricted"
    private const val BACKGROUND_LOCK = "backgroundLock"
    private const val ACCESSIBILITY = "accessibility"
    private const val AUTOSTART = "autostart"

    /** 任务提醒那条通知分类的系统设置页。 */
    private const val REMINDER_CHANNEL = "reminderChannel"

    /** 强提醒那条通知分类的系统设置页。 */
    private const val STRONG_CHANNEL = "strongChannel"

    /**
     * 任务提醒的渠道 id。
     *
     * 这条渠道是 Dart 侧（`ReminderService.channelId`）建的，两边必须逐字
     * 一样，否则系统找不到这一条，跳过去会落在应用的通知总页上。
     */
    private const val REMINDER_CHANNEL_ID = "reminders"

    /**
     * 十一项权限的当前状态，顺序与 Dart 侧 `PermissionBridge.all` 一致。
     *
     * `true` = 已开启，`false` = 没开，`null` = 查不到。
     */
    fun statuses(context: Context): Map<String, Boolean?> = mapOf(
        NOTIFICATIONS to notificationsEnabled(context),
        EXACT_ALARM to canScheduleExactAlarms(context),
        FULL_SCREEN_INTENT to canUseFullScreenIntent(context),
        LOCK_SCREEN to lockScreenVisible(context),
        OVERLAY to Settings.canDrawOverlays(context),
        // 「后台弹出界面」：MIUI / ColorOS 等 ROM 在「应用权限管理」里单独给的
        // 一档，和「悬浮窗」不是同一件事（悬浮窗是盖在别的应用上面，后台弹出
        // 界面是应用切到后台时还能不能弹窗）。没有任何公开接口能读它开没开，
        // 返回 null，界面写「需手动确认」，不猜。
        BACKGROUND_POPUP to null,
        BATTERY to ignoringBatteryOptimizations(context),
        BACKGROUND_UNRESTRICTED to backgroundUnrestricted(context),
        // 后台锁定：任务列表里下拉锁定，各 ROM 的入口和状态都不一样，读不到。
        BACKGROUND_LOCK to null,
        ACCESSIBILITY to accessibilityEnabled(context),
        // 自启动：没有任何官方接口能读。不要猜一个 false 冒充答案。
        AUTOSTART to null,
        // 两条通知分类：用户在系统里把某一类整个关掉之后，提醒就再也收不到了。
        REMINDER_CHANNEL to channelEnabled(context, REMINDER_CHANNEL_ID),
        STRONG_CHANNEL to channelEnabled(context, StrongAlarm.CHANNEL_ID),
    )

    /**
     * 打开某一项对应的系统设置页。
     *
     * 返回 true = 已经跳过去了；false = 打不开（调用方给 toast 兜底）。
     */
    fun open(activity: Activity, key: String): Boolean {
        val packageUri = Uri.parse("package:${activity.packageName}")
        // 「后台弹出界面」要挨个试各家 ROM 私有的权限编辑页，单开一支处理：
        // 它不是「一个 intent」，而是「一串候选」。
        if (key == BACKGROUND_POPUP) {
            return launchFirst(
                activity,
                listOf(
                    // 小米 / 澎湃：应用权限管理 → 后台弹出界面。
                    Intent("miui.intent.action.APP_PERM_EDITOR")
                        .putExtra("extra_pkgname", activity.packageName)
                        .putExtra("extra_title", "后台弹出界面"),
                    // OPPO / realme：安全中心的权限编辑页。
                    Intent("com.coloros.safecenter.permission.start")
                        .putExtra("packageName", activity.packageName),
                ),
            )
        }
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

            // 锁屏显示：系统里叫「锁屏通知」，是**应用级**的一档，在「通知 →
            // 提醒同步」这一页上，不属于任何一条通知分类。
            //
            // 以前这里跳的是「强提醒（锁屏全屏）」那条渠道的设置页：用户点的是
            // 「锁屏显示」，却被带到「强提醒」去——那不是他要找的东西。现在跳
            // 应用的通知设置页，「锁屏通知」就在那一页上。
            LOCK_SCREEN -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)

            // 两条通知分类：直接落到那一条的系统设置页。铃声、锁屏通知、重要度
            // 都在那一页上，用户不用自己在通知总页里一条一条翻。
            REMINDER_CHANNEL -> channelSettings(activity, REMINDER_CHANNEL_ID)
            STRONG_CHANNEL -> channelSettings(activity, StrongAlarm.CHANNEL_ID)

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

    /**
     * 依次试几个各家 ROM 私有的权限编辑页，第一个能打开的就是它。
     *
     * 全都打不开时退回应用详情页——用户至少能进到应用自己的设置里。
     */
    private fun launchFirst(activity: Activity, intents: List<Intent>): Boolean {
        for (intent in intents) {
            try {
                activity.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Exception) {
                // 这一家不认，试下一家。
            }
        }
        return launch(activity, appDetails(activity))
    }

    private fun appDetails(activity: Activity): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
            .setData(Uri.parse("package:${activity.packageName}"))

    /**
     * 某一条通知分类的系统设置页。
     *
     * 渠道还没建出来的时候，系统找不到这一条，跳过去会退到应用的通知总页——
     * 而用户想改的正是这一条的铃声，得先把它建出来，跳过去才真的落在那一条上。
     */
    private fun channelSettings(activity: Activity, channelId: String): Intent {
        ensureChannelExists(activity, channelId)
        return Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
            .putExtra(Settings.EXTRA_CHANNEL_ID, channelId)
    }

    /**
     * 渠道不存在时先建一条。
     *
     * 强提醒那条是原生建的（声音和震动都在原生这边定），所以在这里补建；
     * 任务提醒那条由 Dart 侧建（`ReminderService.ensureChannels`），那边会
     * 先登记好再跳过来。
     */
    private fun ensureChannelExists(activity: Activity, channelId: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (channelId == StrongAlarm.CHANNEL_ID) {
            StrongAlarm.ensureChannel(activity)
        }
    }

    /**
     * 这条通知分类在系统里还开着没有。
     *
     * 用户可以在系统设置里把某一类通知整个关掉：关掉之后这条渠道的重要度变成
     * `IMPORTANCE_NONE`，通知一条也发不出去——这是「提醒不响」最常见的原因之一。
     *
     * 渠道还没建出来（用户一次提醒都没收到过）时读不到，返回 null，界面写
     * 「需手动确认」，不猜。
     */
    private fun channelEnabled(context: Context, channelId: String): Boolean? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return null
        val channel = runCatching {
            manager.getNotificationChannel(channelId)
        }.getOrNull() ?: return null
        return channel.importance != NotificationManager.IMPORTANCE_NONE
    }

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

    /**
     * 强提醒在锁屏上能不能被看见。
     *
     * Android 8 起，「锁屏通知」是**通知渠道**上的一个属性
     * （公开 / 私人 / 隐藏），用户可以在系统里改。渠道建出来时默认
     * [Notification.VISIBILITY_PUBLIC]；用户改成「隐藏」之后，强提醒就只在
     * 通知栏里躺着，锁屏上看不到——这正是用户抱怨「没弹出来」的常见原因之一。
     *
     * 渠道本身还没建出来（用户一次强提醒都没触发过）时读不到，返回 null，
     * 界面写「需手动确认」，不猜。
     */
    private fun lockScreenVisible(context: Context): Boolean? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return null
        val channel = runCatching {
            manager.getNotificationChannel(StrongAlarm.CHANNEL_ID)
        }.getOrNull() ?: return null
        // VISIBILITY_SECRET = 隐藏；PUBLIC / PRIVATE 都还是会在锁屏上出现，
        // 区别只是 PRIVATE 不显示正文。
        return channel.lockscreenVisibility != Notification.VISIBILITY_SECRET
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
