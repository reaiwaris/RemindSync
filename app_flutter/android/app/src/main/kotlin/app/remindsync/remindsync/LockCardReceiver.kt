package app.remindsync.remindsync

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * 锁屏待办卡片的闹钟链：到点醒一次，重算一遍窗口，再排下一次。
 *
 * 醒来的理由只有两个：
 *
 *  * [ACTION_TICK]：闹钟链自己排的——某条待办进入窗口了，或者某条到点了。
 *  * 开机（[Intent.ACTION_BOOT_COMPLETED]）：重启之后系统把闹钟清空了，得重排。
 *
 * 它做的事只有一件：[LockCardNotifier.sync]——重算窗口、挂上 / 撤下通知、
 * 排下一次。链是这么自己延续下去的，不需要应用参与。
 */
class LockCardReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            // 重新开机：把「用户划掉过」忘掉——重启之后用户可能又想看一眼。
            LockCardNotifier.forgetDismissal(context)
        }
        LockCardNotifier.sync(context)
    }
}
