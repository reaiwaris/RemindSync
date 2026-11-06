package app.remindsync.remindsync

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 锁屏上的强提醒页：一个**独立的 FlutterActivity**，跑的是应用自己那个提醒页。
 *
 * ## 为什么不是 MainActivity
 *
 * `showWhenLocked` / `turnScreenOn` 是 **Activity** 的属性。如果挂在 MainActivity
 * 上，用户锁屏后不解锁也能看到整个应用（任务列表、设置全在里面）。这个类带这两个
 * 属性，MainActivity **不带** —— 锁屏亮屏时只会出现这一页。
 *
 * ## 为什么不是上一版的原生 View 页面
 *
 * 上一版用 Kotlin View 重画了一遍提醒页，配色、圆角、字号都和应用里的那一页对不上，
 * 用户看到的是「另一个应用」。现在这一页通过独立 entrypoint
 * [strongReminderMain] 运行 `lib/strong_reminder_main.dart`，渲染的就是应用原本的
 * [StrongReminderScreen]，视觉和手势（上滑关闭、右滑完成）与主应用完全一致。
 *
 * 独立 entrypoint 只构建提醒页这一棵 widget 树：不注册主界面路由、不打开任务库，
 * 所以锁屏上不可能露出任务列表。数据（标题 / 时间 / 任务 id）通过 Intent extra
 * 进来，由 [PAGE_CHANNEL] 的 `getData` 交给 Dart。
 *
 * 页面上按下的动作仍然写进 [StrongActions.ACTION_FILE]，等 Dart 侧下次启动 /
 * 回到前台时执行；引擎随 Activity 一起销毁，不常驻内存。
 */
class StrongReminderFlutterActivity : FlutterActivity() {

    companion object {
        const val EXTRA_TASK_ID = StrongAlarm.EXTRA_TASK_ID
        const val EXTRA_KEY = StrongAlarm.EXTRA_KEY
        const val EXTRA_TITLE = StrongAlarm.EXTRA_TITLE
        const val EXTRA_BODY = StrongAlarm.EXTRA_BODY
        const val EXTRA_DUE_AT = StrongAlarm.EXTRA_DUE_AT

        /** Dart 侧 `strong_reminder_main.dart` 里的 entrypoint 函数名。 */
        const val DART_ENTRYPOINT = "strongReminderMain"

        /** 提醒页取数据 / 报动作。 */
        const val PAGE_CHANNEL = "app.remindsync/strong"

        /** 强震动与关闭：与主应用里那一页用同一条通道。 */
        const val REMINDER_CHANNEL = "app.remindsync/reminder"

        fun intent(
            context: Context,
            taskId: String,
            key: String,
            title: String,
            body: String,
            dueAtMillis: Long,
        ): Intent = Intent(context, StrongReminderFlutterActivity::class.java).apply {
            putExtra(EXTRA_TASK_ID, taskId)
            putExtra(EXTRA_KEY, key)
            putExtra(EXTRA_TITLE, title)
            putExtra(EXTRA_BODY, body)
            putExtra(EXTRA_DUE_AT, dueAtMillis)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
        }
    }

    private var handled = false
    private var pageChannel: MethodChannel? = null

    override fun getDartEntrypointFunctionName(): String = DART_ENTRYPOINT

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 只有这一页在锁屏上可见并点亮屏幕；主界面没有这两个属性。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        // 页面自己画到状态栏 / 手势区下面：窗口透明，避免顶部一条黑色系统栏。
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // 页面用到的两个原生能力：强震动、关闭后收起页面。
        MethodChannel(messenger, REMINDER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "vibrateStrong" -> {
                    vibrateStrong()
                    result.success(true)
                }
                "stopVibration" -> {
                    stopVibration()
                    result.success(true)
                }
                "leaveApp" -> {
                    // 上滑关闭 / 完成 / 稍后最后都会走到这里：只关这一页。
                    // 不能 moveTaskToBack：这一页是独立任务，退到后台会把锁屏留在
                    // 前台，反而更像「应用没关掉」。
                    stopVibration()
                    result.success(true)
                    finish()
                }
                else -> result.notImplemented()
            }
        }

        pageChannel = MethodChannel(messenger, PAGE_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getData" -> result.success(data())
                    // 完成 / 稍后只记录，不在这里 finish：Dart 侧还要走 220ms
                    // 的收尾动画，再由 leaveApp 统一关闭。
                    "complete" -> {
                        recordAction(StrongActions.ACTION_DONE)
                        result.success(true)
                    }
                    "snooze" -> {
                        // 页面固定 5 分钟，但把数字带过来，Dart 侧改了也不用动原生。
                        val minutes = call.argument<Number>("minutes")?.toInt() ?: 5
                        recordAction(StrongActions.ACTION_SNOOZE, minutes)
                        result.success(true)
                    }
                    "dismiss" -> {
                        result.success(true)
                        finish()
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // singleTop：连响两次时复用同一个页面，把新内容推给 Dart。
        setIntent(intent)
        handled = false
        pageChannel?.invokeMethod("update", data())
    }

    /** 交给 Dart 的提醒内容；`dueAt` 是任务本身的时间，不是提前量那一刻。 */
    private fun data(): Map<String, Any> {
        val current = intent
        return mapOf(
            "taskId" to current.getStringExtra(EXTRA_TASK_ID).orEmpty(),
            "key" to current.getStringExtra(EXTRA_KEY).orEmpty(),
            "title" to current.getStringExtra(EXTRA_TITLE).orEmpty(),
            "body" to current.getStringExtra(EXTRA_BODY).orEmpty(),
            "dueAt" to current.getLongExtra(EXTRA_DUE_AT, 0L),
        )
    }

    private fun recordAction(action: String, minutes: Int = 5) {
        if (handled) return
        handled = true
        val current = intent
        val taskId = current.getStringExtra(EXTRA_TASK_ID).orEmpty()
        val key = current.getStringExtra(EXTRA_KEY).orEmpty()
        StrongActions.append(this, taskId, action, minutes)
        StrongActions.cancelNotification(this, key)
        stopVibration()
    }

    override fun onDestroy() {
        stopVibration()
        super.onDestroy()
        // FlutterActivity 自己创建的引擎默认随 Activity 销毁，这里不用手动 destroy。
    }

    private fun vibrator(): Vibrator? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }

    /** 和 Flutter 那一页同一段「叫醒」节奏：1.2 秒震、0.4 秒停，循环到处理为止。 */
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
        runCatching { vibrator()?.cancel() }
    }
}
