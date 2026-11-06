package app.remindsync.remindsync

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter 与原生之间唯一的一条桥：数据变了，让桌面小组件重画一次。
 *
 * Flutter 侧先写好快照（SharedPreferences 里的 `widget_snapshot`），再调
 * `refresh`；这里只负责在主线程上通知 AppWidgetManager。
 */
class MainActivity : FlutterActivity() {

    private val channelName = "app.remindsync/widgets"

    /// 被强提醒闹钟拉起时带进来的任务 id，交给 Flutter 取走一次。
    private var pendingStrongTaskId: String? = null
    private val reminderChannel = "app.remindsync/reminder"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 剪贴板快捷添加：悬浮窗把任务写进队列文件，这里交给 Flutter 落库。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.remindsync/quickadd")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "popPending" -> {
                        val file = java.io.File(filesDir, "pending_clip_tasks.json")
                        val text = if (file.exists()) file.readText() else "[]"
                        runCatching { file.delete() }
                        result.success(text)
                    }
                    "setEnabled" -> {
                        val on = (call.arguments as? Boolean) ?: true
                        java.io.File(filesDir, "quick_add_enabled")
                            .writeText(if (on) "1" else "0")
                        result.success(true)
                    }
                    "setSources" -> {
                        val map = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        for ((key, value) in map) {
                            if (key is String && value is Boolean) {
                                ClipWatchService.setSource(applicationContext, key, value)
                            }
                        }
                        result.success(true)
                    }
                    "setLabels" -> {
                        val labels = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        val prefs = getSharedPreferences("remindsync_quick_labels", MODE_PRIVATE)
                        val editor = prefs.edit()
                        for ((key, value) in labels) {
                            if (key is String && value is String) editor.putString(key, value)
                        }
                        editor.apply()
                        result.success(true)
                    }
                    "testOverlay" -> {
                        // 用一条示例任务把悬浮卡弹出来：用户在设置里点一下就能
                        // 验证「悬浮窗权限 + 无障碍」这条链路通不通。
                        val sample = QuickTask(
                            "去乌市",
                            System.currentTimeMillis() + 90 * 60 * 1000L,
                        )
                        Handler(Looper.getMainLooper()).post {
                            QuickAddOverlay.show(applicationContext, sample)
                        }
                        result.success(true)
                    }
                    "openAccessibility" -> {
                        ClipWatchService.openSettings(applicationContext)
                        result.success(true)
                    }
                    "accessibilityEnabled" -> {
                        result.success(isAccessibilityOn())
                    }
                    "canOverlay" -> {
                        result.success(android.provider.Settings.canDrawOverlays(this))
                    }
                    else -> result.notImplemented()
                }
            }
        // 「后台及时同步」开关：Dart 侧读完偏好 / 用户拨动开关时把值发过来，
        // 这里负责 enqueue / cancel 那个 15 分钟的周期任务。
        //
        // 为什么值要存在原生这边：MainActivity.onCreate 在 Flutter 起来之前就要
        // 按开关排程（见下面的 onCreate），那时读不到 Dart 的偏好。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SyncCheckWorker.CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        SyncWorkScheduler.setEnabled(applicationContext, enabled)
                        result.success(enabled)
                    }
                    "isEnabled" -> {
                        result.success(SyncWorkScheduler.isEnabled(applicationContext))
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        val payload = call.arguments as? String
                        if (payload != null) {
                            TaskWidgetProvider.saveSnapshot(applicationContext, payload)
                        }
                        Handler(Looper.getMainLooper()).post {
                            TaskWidgetProvider.refresh(applicationContext)
                            result.success(true)
                        }
                    }
                    "refresh" -> {
                        // updateAppWidget 必须在主线程调用。
                        Handler(Looper.getMainLooper()).post {
                            TaskWidgetProvider.refresh(applicationContext)
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 强提醒页面用的两个原生能力：强震动、关闭页面时退回用户原来的应用。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, reminderChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "vibrateStrong" -> {
                        vibrateStrong()
                        result.success(true)
                    }
                    "stopVibration" -> {
                        stopVibration()
                        result.success(true)
                    }
                    "scheduleStrong" -> {
                        val taskId = call.argument<String>("taskId")
                        val at = call.argument<Number>("at")?.toLong()
                        val key = call.argument<String>("key") ?: taskId
                        val title = call.argument<String>("title") ?: ""
                        val body = call.argument<String>("body") ?: ""
                        // 任务本身的时间：提醒页显示的就是它，不是提前量那一刻。
                        val dueAt =
                            call.argument<Number>("dueAt")?.toLong() ?: at ?: 0L
                        if (taskId != null && at != null) {
                            StrongAlarm.schedule(
                                applicationContext,
                                taskId,
                                at,
                                key ?: taskId,
                                title,
                                body,
                                dueAt,
                            )
                        }
                        result.success(true)
                    }
                    "cancelStrong" -> {
                        val taskId = call.argument<String>("taskId")
                        val key = call.argument<String>("key") ?: taskId
                        if (taskId != null) {
                            StrongAlarm.cancel(applicationContext, taskId, key ?: taskId)
                        }
                        result.success(true)
                    }
                    "showStrongTest" -> {
                        val title = call.argument<String>("title") ?: "强提醒"
                        val body = call.argument<String>("body") ?: ""
                        StrongAlarm.showTest(applicationContext, title, body)
                        result.success(true)
                    }
                    "popStrongActions" -> {
                        // 锁屏提醒页上按的「完成 / 稍后」：交给 Dart 侧执行。
                        result.success(StrongActions.popActions(applicationContext))
                    }
                    "canOverlay" -> result.success(StrongAlarm.canDrawOverlays(applicationContext))
                    "requestOverlay" -> {
                        StrongAlarm.requestOverlay(this)
                        result.success(true)
                    }
                    "takeStrongTaskId" -> {
                        val id = pendingStrongTaskId
                        pendingStrongTaskId = null
                        result.success(id)
                    }
                    "leaveApp" -> {
                        // 让用户回到他刚才在用的东西，而不是停在我们的首页。
                        Handler(Looper.getMainLooper()).post {
                            moveTaskToBack(true)
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // 冷启动时先记下意图里带的强提醒任务。
        pendingStrongTaskId = intent?.getStringExtra(StrongAlarm.EXTRA_TASK_ID)
        super.onCreate(savedInstanceState)
        // 按用户的「后台及时同步」开关排程 / 撤销 15 分钟的周期任务。
        //
        // 放在这里而不是只放在设置页的开关回调里：用户可能清过数据、换过设备，
        // 或者应用被系统杀掉后重新拉起——每次启动都按持久化的开关对齐一次，
        // 排程就不会因为一次进程死亡而丢掉。
        // 排程失败绝不能让应用起不来：WorkManager 在某些机型/初始化状态下会抛，
        // 这里必须兜住（1.85.11 就是因为没兜住，装上直接闪退）。
        runCatching {
            SyncWorkScheduler.apply(
                applicationContext,
                SyncWorkScheduler.isEnabled(applicationContext),
            )
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // 应用已在前台/后台时，闹钟再次拉起的路径。
        pendingStrongTaskId = intent.getStringExtra(StrongAlarm.EXTRA_TASK_ID)
    }

    override fun onDestroy() {
        stopVibration()
        super.onDestroy()
    }

    private fun vibrator(): Vibrator? {
        val context = applicationContext
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    /**
     * 强震动：长脉冲 + 短间隔，循环到用户处理为止。
     *
     * 睡着的人对短促的「滴」几乎没反应，需要有间隔的长震：1.2 秒震、0.4 秒停、
     * 再来一次长震、然后 0.8 秒的长间隔，形成一个「叫醒」节奏而不是连续的嗡鸣。
     * 重复 0 表示无限循环，直到 stopVibration 为止。
     */
    private fun vibrateStrong() {
        val vibrator = vibrator() ?: return
        if (!vibrator.hasVibrator()) return
        val pattern = longArrayOf(0, 1200, 400, 900, 400, 1200, 800)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createWaveform(pattern, 0))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(pattern, 0)
        }
    }

    private fun stopVibration() {
        vibrator()?.cancel()
    }

    /** 本应用的无障碍服务是否已经在系统里打开。 */
    private fun isAccessibilityOn(): Boolean {
        val expected = "$packageName/${ClipWatchService::class.java.name}"
        val enabled = android.provider.Settings.Secure.getString(
            contentResolver,
            android.provider.Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ) ?: return false
        return enabled.split(':').any { it.equals(expected, ignoreCase = true) }
    }
}
