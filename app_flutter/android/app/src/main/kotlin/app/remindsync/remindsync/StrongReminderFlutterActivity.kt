package app.remindsync.remindsync

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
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
 * 页面上按下的动作写进 [StrongActions.ACTION_FILE]，等 Dart 侧下次启动 /
 * 回到前台时更新任务状态。**但「稍后」不依赖它**：点稍后的那一刻，这里会立刻
 * 调 [StrongAlarm.schedule] 把下一次闹钟排到 now + N 分钟（见 [snooze]），
 * 所以即使用户一直不打开应用、进程早被系统收走，5 分钟后照样会再弹一次。
 *
 * ## 主题
 *
 * 窗口底色跟着用户在应用里选的主题走（读 `FlutterSharedPreferences` 里的
 * `flutter.theme_mode`，和 Dart 侧 `ThemePreference` 是同一个 key）。写死深色的
 * 话，浅色主题的用户在引擎画出第一帧之前会先看到一片黑。
 */
class StrongReminderFlutterActivity : FlutterActivity() {

    companion object {
        const val EXTRA_TASK_ID = StrongAlarm.EXTRA_TASK_ID
        const val EXTRA_KEY = StrongAlarm.EXTRA_KEY
        const val EXTRA_TITLE = StrongAlarm.EXTRA_TITLE
        const val EXTRA_BODY = StrongAlarm.EXTRA_BODY
        const val EXTRA_DUE_AT = StrongAlarm.EXTRA_DUE_AT
        const val EXTRA_PRIORITY = StrongAlarm.EXTRA_PRIORITY
        const val EXTRA_PRIORITY_COLOR = StrongAlarm.EXTRA_PRIORITY_COLOR

        /** Dart 侧 `strong_reminder_main.dart` 里的 entrypoint 函数名。 */
        const val DART_ENTRYPOINT = "strongReminderMain"

        /** 提醒页取数据 / 报动作。 */
        const val PAGE_CHANNEL = "app.remindsync/strong"

        /** 强震动与关闭：与主应用里那一页用同一条通道。 */
        const val REMINDER_CHANNEL = "app.remindsync/reminder"

        /**
         * 这一页最多停留多久（毫秒）。
         *
         * 用户反馈「强提醒弹出来就一直亮屏、一直震，耗电」。Dart 那一侧会在
         * 5 分钟之后自己把页面收掉（见 `StrongReminderScreen` 的 `autoCloseAfter`），
         * 但那要靠 Dart 引擎活着。
         *
         * 万一引擎没起来、或者 Dart 卡住，这一页就会一直亮着、震动一直循环
         * ——所以原生这里再挂一道**看门狗**：到点无条件停震动 + finish 掉这个
         * Activity，屏幕不会一直烧电。
         *
         * 比 Dart 侧多给 30 秒余量：正常路径是 Dart 先关（它还带一个倒计时，
         * 用户看得见），看门狗只是兜底。
         */
        const val AUTO_CLOSE_MILLIS = 5 * 60 * 1000L + 30 * 1000L

        fun intent(
            context: Context,
            taskId: String,
            key: String,
            title: String,
            body: String,
            dueAtMillis: Long,
            priority: String = "none",
            priorityColor: String = "",
        ): Intent = Intent(context, StrongReminderFlutterActivity::class.java).apply {
            putExtra(EXTRA_TASK_ID, taskId)
            putExtra(EXTRA_KEY, key)
            putExtra(EXTRA_TITLE, title)
            putExtra(EXTRA_BODY, body)
            putExtra(EXTRA_DUE_AT, dueAtMillis)
            // 优先级和它的颜色：提醒页标题上方那条色条按这个画。
            putExtra(EXTRA_PRIORITY, priority)
            putExtra(EXTRA_PRIORITY_COLOR, priorityColor)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
        }
    }

    private var handled = false
    private var pageChannel: MethodChannel? = null

    /** 看门狗的定时器：到点无条件把这一页收掉。 */
    private val autoCloseHandler = Handler(Looper.getMainLooper())
    private val autoCloseTask = Runnable {
        stopVibration()
        finish()
    }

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
        // 引擎画出第一帧之前，用户看到的就是这块窗口底色：它必须和
        // StrongReminderTheme 里写死的那一档（深色）区分开，跟着偏好走。
        applyWindowBackground()
        // 看门狗：这一页最多亮这么久，到点自己收掉（见 AUTO_CLOSE_MILLIS）。
        scheduleAutoClose()
    }

    /**
     * 挂上看门狗。
     *
     * 正常路径是 Dart 侧在 5 分钟时关页（带倒计时，用户看得见）。这里的
     * 定时器只是**兜底**：引擎没起来、Dart 卡住、或者用户干脆不碰手机时，
     * 锁屏上这一页也一定会被收掉——屏幕不一直亮、马达不一直转。
     */
    private fun scheduleAutoClose() {
        autoCloseHandler.removeCallbacks(autoCloseTask)
        autoCloseHandler.postDelayed(autoCloseTask, AUTO_CLOSE_MILLIS)
    }

    /**
     * 让窗口底色跟用户选的主题一致。
     *
     * 读的是 shared_preferences 插件的那份文件（`FlutterSharedPreferences`，
     * 每一项都带 `flutter.` 前缀），也就是 Dart 侧 `ThemePreference` 写的同一个
     * key——锁屏这一页是独立引擎，只能从存储里拿。
     *
     * `system` / 读不到：按系统当前的深色开关走。
     */
    private fun applyWindowBackground() {
        val color = Color.parseColor(if (prefersDark()) "#0B0B0A" else "#FFFFFF")
        window.setBackgroundDrawable(ColorDrawable(color))
    }

    private fun prefersDark(): Boolean {
        val stored = runCatching {
            getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getString("flutter.theme_mode", null)
        }.getOrNull()
        return when (stored) {
            "dark" -> true
            "light" -> false
            else -> (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
                Configuration.UI_MODE_NIGHT_YES
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // 页面用到的两个原生能力：强震动、关闭后收起页面。
        MethodChannel(messenger, REMINDER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "vibrateStrong" -> {
                    vibrateStrong(call.arguments)
                    result.success(true)
                }
                "stopVibration" -> {
                    stopVibration()
                    result.success(true)
                }
                "previewVibration" -> {
                    previewVibration(call.arguments)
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
                    // 完成 / 稍后都不在这里 finish：Dart 侧还要走收尾动画（稍后还会
                    // 先显示一句「已稍后 N 分钟」），再由 leaveApp 统一关闭。
                    "complete" -> {
                        recordAction(StrongActions.ACTION_DONE)
                        result.success(true)
                    }
                    "snooze" -> {
                        // 页面会把自己的分钟数带过来（默认 5）。
                        val minutes = call.argument<Number>("minutes")?.toInt()
                            ?: StrongActions.DEFAULT_SNOOZE_MINUTES
                        // 返回 true 表示闹钟**已经排上**：Dart 侧据此显示「已稍后」。
                        result.success(snooze(minutes))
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
        // 又响了一次：给这一轮新的时间窗口，看门狗跟着重开。
        scheduleAutoClose()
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
            // 优先级和颜色：标题上方那条色条就按它画，不再一律是灰的。
            "priority" to current.getStringExtra(EXTRA_PRIORITY).orEmpty().ifEmpty { "none" },
            "priorityColor" to current.getStringExtra(EXTRA_PRIORITY_COLOR).orEmpty(),
        )
    }

    private fun recordAction(action: String, minutes: Int = StrongActions.DEFAULT_SNOOZE_MINUTES) {
        if (handled) return
        handled = true
        val current = intent
        val taskId = current.getStringExtra(EXTRA_TASK_ID).orEmpty()
        val key = current.getStringExtra(EXTRA_KEY).orEmpty()
        StrongActions.append(this, taskId, action, minutes)
        StrongActions.cancelNotification(this, key)
        stopVibration()
    }

    /**
     * 「稍后 N 分钟」：**先在原生侧重排闹钟**，再把动作记进队列。
     *
     * 这就是「点了稍后什么都没发生」的修法。以前这里只写了
     * `StrongActions.append(...)`，真正重排要等 Dart 侧（主应用）下次启动 / 回到
     * 前台跑 `HomeShell._drainStrongActions`。锁屏场景下用户不会打开应用，队列
     * 永远没有执行者，闹钟自然没排上——5 分钟后什么都不发生。
     *
     * 现在闹钟在进程里就地排上（AlarmManager，到点由 [StrongReminderReceiver]
     * 拉起全屏页），不依赖应用进程活着；队列只留给 Dart 侧更新任务状态，
     * 并且带上 `rescheduled = true`，免得它再排一次把时间往后推。
     *
     * @return true = 闹钟真的排上了。
     */
    private fun snooze(minutes: Int): Boolean {
        if (handled) return false
        val current = intent
        val taskId = current.getStringExtra(EXTRA_TASK_ID).orEmpty()
        val key = current.getStringExtra(EXTRA_KEY).orEmpty()
        // 1 分钟起步、最长一天：页面上给的是 5，调用方改坏了也不至于排个负数。
        val minutesSafe = minutes.coerceIn(1, 24 * 60)
        val at = System.currentTimeMillis() + minutesSafe * 60_000L
        // 这里的 key 必须和 Dart 侧 cancelStrongAlarm 的 `snooze:$taskId` 一致。
        val scheduled = StrongAlarm.schedule(
            context = this,
            taskId = taskId,
            atMillis = at,
            key = StrongActions.snoozeKey(taskId),
            title = current.getStringExtra(EXTRA_TITLE).orEmpty(),
            body = current.getStringExtra(EXTRA_BODY).orEmpty(),
            // 下一次响的时候，页面上显示的就是「几分钟后」这个时刻。
            dueAtMillis = at,
            // 优先级和颜色一起带走：稍后那一次的头顶上还是同一条色条。
            priority = current.getStringExtra(EXTRA_PRIORITY).orEmpty().ifEmpty { "none" },
            priorityColor = current.getStringExtra(EXTRA_PRIORITY_COLOR).orEmpty(),
        )
        StrongActions.append(
            this,
            taskId,
            StrongActions.ACTION_SNOOZE,
            minutesSafe,
            rescheduled = scheduled,
        )
        handled = true
        StrongActions.cancelNotification(this, key)
        stopVibration()
        return scheduled
    }

    override fun onDestroy() {
        autoCloseHandler.removeCallbacks(autoCloseTask)
        stopVibration()
        super.onDestroy()
        // FlutterActivity 自己创建的引擎默认随 Activity 销毁，这里不用手动 destroy。
    }

    /**
     * 强震动：按用户在「外观」里选的「震动节奏」播，循环到用户处理为止。
     *
     * 节奏由 Dart 侧定义并传过来（见 `lib/data/strong_vibration.dart`），这里
     * 只负责照着播。锁屏那个独立引擎在 `runApp` 之前就把用户选的那一档读
     * 出来了（`lib/strong_reminder_main.dart`），和主应用里那一页是同一套，
     * 两边听起来才是一回事。
     */
    private fun vibrateStrong(arguments: Any?) {
        val steps = StrongVibration.stepsFrom(arguments)
        StrongVibration.start(this, if (steps.isEmpty()) null else steps)
    }

    /** 试听某一档节奏：播一遍就停。 */
    private fun previewVibration(arguments: Any?) {
        val steps = StrongVibration.stepsFrom(arguments)
        StrongVibration.preview(this, if (steps.isEmpty()) null else steps)
    }

    private fun stopVibration() {
        StrongVibration.stop(this)
    }
}
