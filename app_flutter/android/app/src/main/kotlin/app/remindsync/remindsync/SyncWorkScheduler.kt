package app.remindsync.remindsync

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequest
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

/**
 * 后台及时同步的排程：一个**唯一**的周期任务。
 *
 * ## 为什么是 WorkManager，而不是 Dart 的 Timer
 *
 * Android 12+ 的 Cached App Freezer 会把长时间在后台的进程整个冻住，Dart 里的
 * 定时器全部停止——这是系统行为，自启动 / 后台白名单 / 锁屏权限都绕不过去。
 * WorkManager 的任务由系统（JobScheduler）持有，进程被冻结、甚至被「上滑杀进程」
 * 之后仍然会到点把进程拉起来一次。系统对周期任务的下限是 15 分钟，所以这里
 * 只能写 15 分钟，不承诺精确时刻。
 *
 * ## 开关
 *
 * 「后台及时同步」是用户关掉后台检查的唯一入口。开关值存在独立的
 * SharedPreferences（`remindsync_sync_work`）里，而不是 Dart 那边那个数据库：
 * [MainActivity.onCreate] 在 Flutter 起来之前就要按它决定排不排任务。
 * Dart 侧在启动读完偏好后、以及用户拨动开关时，通过 `app.remindsync/syncwork`
 * 通道把同一个值写回来（[SyncCheckWorker.CHANNEL] 的 `setEnabled`）。
 */
object SyncWorkScheduler {

    /** 排队的任务名。唯一任务策略下，这个名字就是「那一个」周期任务。 */
    const val UNIQUE_WORK_NAME = "remindsync-background-sync"

    private const val PREFS = "remindsync_sync_work"
    private const val KEY_ENABLED = "background_sync_enabled"

    /** 用户有没有打开「后台及时同步」。没存过就是开（和 Dart 侧默认值一致）。 */
    fun isEnabled(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean(KEY_ENABLED, true)

    /**
     * 记下开关并立刻生效：开 → 排队，关 → 撤掉已经排着的任务。
     *
     * 关掉时必须 [WorkManager.cancelUniqueWork]：只把布尔值改成 false 的话，
     * 已经排进系统的那个周期任务还会在 15 分钟后把进程拉起来跑一次。
     */
    fun setEnabled(context: Context, enabled: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_ENABLED, enabled)
            .apply()
        apply(context, enabled)
    }

    /** 按开关排程 / 取消。可重复调用：开着的任务用 KEEP 保留原排期，不会重置计时。 */
    fun apply(context: Context, enabled: Boolean) {
        val workManager = WorkManager.getInstance(context.applicationContext)
        if (enabled) {
            // KEEP：应用每次启动都会走到这里，不能因此把「15 分钟后」重新计时，
            // 否则用户频繁开合应用时后台检查反而永远不到点。
            workManager.enqueueUniquePeriodicWork(
                UNIQUE_WORK_NAME,
                ExistingPeriodicWorkPolicy.KEEP,
                request(),
            )
        } else {
            workManager.cancelUniqueWork(UNIQUE_WORK_NAME)
        }
    }

    /**
     * 15 分钟一次的周期任务，只在有网时跑。
     *
     * 没有常驻通知、没有前台服务：用户明确不要一条一直挂着的通知。
     */
    private fun request(): PeriodicWorkRequest =
        PeriodicWorkRequestBuilder<SyncCheckWorker>(15, TimeUnit.MINUTES)
            .setConstraints(
                Constraints.Builder()
                    .setRequiredNetworkType(NetworkType.CONNECTED)
                    .build()
            )
            .build()
}
