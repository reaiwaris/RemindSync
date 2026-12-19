package app.remindsync.remindsync

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * 锁屏卡片（小组件）的闹钟链：到点醒一次，重算一遍窗口，再排下一次。
 *
 * 醒来的理由只有两个：
 *
 *  * [ACTION_TICK]：闹钟链自己排的——某条待办进入窗口了，或者某条到点了。
 *  * 开机（[Intent.ACTION_BOOT_COMPLETED]）/ 应用更新（[Intent.ACTION_MY_PACKAGE_REPLACED]）：
 *    系统清空了闹钟或旧服务没有启动，得重排并重启常驻浮层。
 *
 * 它做的事只有一件：[LockCardNotifier.sync]——重算窗口、刷新小组件、排下一次。
 * 链是这么自己延续下去的，不需要应用参与。
 */
class LockCardReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            // 重新开机：强制重画一次。小组件在锁屏上是用户自己加的，重启后要
            // 保证内容和当前窗口一致。
            LockCardNotifier.forgetSignature(context)
        }
        LockCardNotifier.sync(context)
    }
}
