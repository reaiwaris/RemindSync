package app.remindsync.remindsync

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings

/**
 * 强提醒的「悬浮窗级」通道。
 *
 * 普通通知的 fullScreenIntent 在**用户正在用手机**时会被系统降级成横幅，必须点一下
 * 才进页面——这是 Android 的规则，应用绕不过去。但有一条官方例外：**拿到
 * SYSTEM_ALERT_WINDOW（显示在其他应用上层）之后，允许后台启动 Activity**。
 * 所以这里用 AlarmManager 排一个精确闹钟，到点由广播直接拉起 MainActivity，
 * 再让 Flutter 跳到全屏提醒页。
 *
 * 需要用户在「特殊应用权限」里允许悬浮窗；没有这个权限时后台启动会被系统拒绝，
 * 只能退回到通知那条路。
 */
object StrongAlarm {
    const val EXTRA_TASK_ID = "strongTaskId"

    /**
     * [key] 只用来区分「同一个任务的第几条提醒」（提前 5 分钟、提前 10 分钟…），
     * [taskId] 才是打开全屏页要用的任务 id。
     *
     * 之前两者是同一个字符串，Dart 为了不互相覆盖把 `任务id#0` 塞进来，于是
     * 全屏页拿到的 id 找不到任务，只能退回到首页——用户看到的就是「点了应用
     * 打开，却没有强提醒」。
     */
    private fun pendingIntent(context: Context, taskId: String, key: String): PendingIntent {
        val intent = Intent(context, StrongReminderReceiver::class.java).apply {
            putExtra(EXTRA_TASK_ID, taskId)
            // 用 key 做 action，多个任务 / 多个提前量之间互不覆盖。
            action = "app.remindsync.STRONG.$key"
        }
        return PendingIntent.getBroadcast(
            context,
            key.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /** 排一个到点直接拉起全屏页的闹钟。 */
    fun schedule(context: Context, taskId: String, atMillis: Long, key: String = taskId) {
        if (atMillis <= System.currentTimeMillis()) return
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val pi = pendingIntent(context, taskId, key)
        val info = AlarmManager.AlarmClockInfo(atMillis, pi)
        alarm.setAlarmClock(info, pi)
    }

    fun cancel(context: Context, taskId: String, key: String = taskId) {
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        alarm.cancel(pendingIntent(context, taskId, key))
    }

    /** 是否拿到了「显示在其他应用上层」。 */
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

/** 到点：直接把提醒页拉起来。 */
class StrongReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val taskId = intent.getStringExtra(StrongAlarm.EXTRA_TASK_ID) ?: return
        val launch = Intent(context, MainActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
            putExtra(StrongAlarm.EXTRA_TASK_ID, taskId)
        }
        try {
            context.startActivity(launch)
        } catch (_: Exception) {
            // 没有悬浮窗权限时这里会被系统拦下——通知那条路还在，用户点一下也能到。
        }
    }
}
