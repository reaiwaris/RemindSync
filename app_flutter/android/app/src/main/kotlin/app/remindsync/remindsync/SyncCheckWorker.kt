package app.remindsync.remindsync

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.GeneratedPluginRegistrant
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * 后台及时同步的一次执行：**一次轻量检查**，发现了变化才跑一轮完整同步。
 *
 * ## 为什么需要 headless 引擎
 *
 * 被冻结 / 被杀掉之后，应用自己的那个 Flutter 引擎和 Dart 隔离区都不在了，
 * 所以这里起一个临时的 [FlutterEngine]（没有任何 Activity / View），让它执行
 * [DART_ENTRYPOINT] 这个独立的 Dart 入口。入口只做一次 manifest 检查和一次
 * 完整同步，做完通过 [CHANNEL] 把结果报回来，引擎随即销毁——不常驻、不留通知。
 *
 * ## 结果怎么回给 WorkManager
 *
 * Dart 没法直接构造 `ListenableWorker.Result`，所以结果走 MethodChannel：
 * Dart 在 `finally` 里发 `finished`，参数是 [BackgroundSyncStatus] 里的一个
 * 字符串。这里据此决定：
 *
 *  * `network` → [Result.retry]：网络受限 / 网盘暂时连不上，交给 WorkManager
 *    按退避策略稍后再试；
 *  * `throttled` → [Result.success]：网盘限流冷却中，**绝不能重试**，否则只会
 *    被封得更久；
 *  * 其余（开关关着 / 没配置 / 没变化 / 同步成功 / 其它失败）→ [Result.success]：
 *    周期任务下一轮自然会再来，不需要额外重试。
 *
 * ## 引擎的生命周期
 *
 * 引擎在主线程上创建和销毁（FlutterEmbedder 的常规要求），Worker 线程只等着。
 * 最长等 [TIMEOUT_SECONDS]；超时也必须销毁引擎，否则下一轮周期任务会再起一个
 * Dart VM。
 */
class SyncCheckWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {

    companion object {
        private const val TAG = "SyncCheckWorker"

        /**
         * Dart 入口函数名。**必须**与 root library（`lib/main.dart`）里的函数名
         * 逐字一致：AOT 快照按这个名字查找入口，差一个字母真机上就是「找不到」。
         * `test/background_sync_test.dart` 会比对两边。
         */
        const val DART_ENTRYPOINT = "backgroundSyncMain"

        /** 后台引擎与 Dart 之间的通道。 */
        const val CHANNEL = "app.remindsync/syncwork"

        private const val METHOD_FINISHED = "finished"
        private const val ARG_STATUS = "status"

        /** Dart 侧最多跑这么久。完整同步在很差的网络下可能要几分钟。 */
        private const val TIMEOUT_SECONDS = 300L

        // 这些字符串与 `lib/background_sync_main.dart` 的 BackgroundSyncStatus
        // 逐字一致（有测试比对）。
        const val STATUS_DISABLED = "disabled"
        const val STATUS_SKIPPED = "skipped"
        const val STATUS_UNCHANGED = "unchanged"
        const val STATUS_SYNCED = "synced"
        const val STATUS_THROTTLED = "throttled"
        const val STATUS_NETWORK = "network"
        const val STATUS_FAILED = "failed"
    }

    override fun doWork(): Result {
        // 任务排队之后用户可能又把开关关掉了：这一轮已经被系统拉起，不能再跑，
        // 否则「关掉后台检查」会拖到下一次才生效。
        if (!SyncWorkScheduler.isEnabled(applicationContext)) {
            Log.i(TAG, "background sync is off; skipping this run")
            return Result.success()
        }

        val status = AtomicReference<String?>(null)
        val finished = CountDownLatch(1)
        val engineRef = AtomicReference<FlutterEngine?>(null)
        val mainHandler = Handler(Looper.getMainLooper())

        mainHandler.post {
            try {
                // 用 headless 引擎：没有 Surface、没有 Activity，只跑 Dart。
                // 第三个参数 false = 不自动注册插件，下面显式注册，避免注册两遍。
                val engine = FlutterEngine(applicationContext, null, false)
                engineRef.set(engine)
                // sqflite / shared_preferences 这些插件要在后台引擎里也能用：
                // 任务库和同步配置都从它们读。
                GeneratedPluginRegistrant.registerWith(engine)
                MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                    .setMethodCallHandler { call, reply ->
                        if (call.method == METHOD_FINISHED) {
                            status.compareAndSet(null, call.argument<String>(ARG_STATUS))
                            reply.success(true)
                            finished.countDown()
                        } else {
                            reply.notImplemented()
                        }
                    }
                val entrypoint = DartExecutor.DartEntrypoint(
                    FlutterInjector.instance().flutterLoader().findAppBundlePath(),
                    DART_ENTRYPOINT,
                )
                engine.dartExecutor.executeDartEntrypoint(entrypoint)
            } catch (error: Throwable) {
                // 引擎起不来（例如 AOT 里没有这个入口）也要把等待放掉，
                // 否则 Worker 会一直等到超时。
                Log.e(TAG, "could not start the headless sync engine", error)
                status.compareAndSet(null, STATUS_FAILED)
                finished.countDown()
            }
        }

        val completed = finished.await(TIMEOUT_SECONDS, TimeUnit.SECONDS)

        // 无论成功、失败还是超时，引擎都必须销毁。销毁要在主线程上做；
        // 等它完成再返回，避免 Worker 结束时引擎还挂在后台。
        val destroyed = CountDownLatch(1)
        mainHandler.post {
            try {
                engineRef.getAndSet(null)?.destroy()
            } catch (error: Throwable) {
                Log.w(TAG, "could not destroy the headless sync engine", error)
            } finally {
                destroyed.countDown()
            }
        }
        destroyed.await(15, TimeUnit.SECONDS)

        if (!completed) {
            Log.w(TAG, "background sync did not report back within ${TIMEOUT_SECONDS}s")
            // 没拿到结果（Dart 卡住 / 引擎崩溃）：按可恢复处理，稍后再试。
            return Result.retry()
        }

        val result = status.get()
        Log.i(TAG, "background sync finished: $result")
        return when (result) {
            // 限流冷却中：这一轮到此为止，重试只会被封得更久。
            STATUS_THROTTLED,
            STATUS_DISABLED,
            STATUS_SKIPPED,
            STATUS_UNCHANGED,
            STATUS_SYNCED,
            STATUS_FAILED -> Result.success()

            // 网络受限 / 网盘不可达：WorkManager 按退避策略重试。
            STATUS_NETWORK -> Result.retry()

            // 理论上到不了这里；保守地当作成功，交给下一轮周期任务。
            else -> Result.success()
        }
    }
}
