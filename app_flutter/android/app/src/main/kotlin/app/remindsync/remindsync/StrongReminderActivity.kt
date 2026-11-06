package app.remindsync.remindsync

import android.app.Activity
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.Gravity
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject

/**
 * 锁屏上的强提醒页：一个**独立的轻量 Activity**，不加载主界面、不碰任务数据。
 *
 * 为什么必须独立：`showWhenLocked` / `turnScreenOn` 是 **Activity** 的属性。
 * 如果挂在 MainActivity 上，用户锁屏后不解锁也能看到整个应用（任务列表、设置全在
 * 里面）——这正是要修的问题。现在主界面没有这个属性，只有这一页有；它由全屏
 * Intent 通知拉起，显示「标题 + 时间 + 完成 / 稍后」，做完就退出。
 *
 * 页面上按下的动作会写进 [ACTION_FILE]，等 Flutter 侧下次启动 / 回到前台时取走
 * 执行（应用被杀掉时没法直接改数据库）。
 */
class StrongReminderActivity : Activity() {

    companion object {
        const val EXTRA_TASK_ID = StrongAlarm.EXTRA_TASK_ID
        const val EXTRA_KEY = StrongAlarm.EXTRA_KEY
        const val EXTRA_TITLE = StrongAlarm.EXTRA_TITLE
        const val EXTRA_BODY = StrongAlarm.EXTRA_BODY

        /** 页面上按下的动作暂存在这里，交给 Dart 侧执行。 */
        const val ACTION_FILE = "strong_actions.json"

        const val ACTION_DONE = "done"
        const val ACTION_SNOOZE = "snooze"

        fun intent(
            context: Context,
            taskId: String,
            key: String,
            title: String,
            body: String,
        ): Intent = Intent(context, StrongReminderActivity::class.java).apply {
            putExtra(EXTRA_TASK_ID, taskId)
            putExtra(EXTRA_KEY, key)
            putExtra(EXTRA_TITLE, title)
            putExtra(EXTRA_BODY, body)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
        }

        /** 读出并清空待执行的动作（Dart 侧调用）。 */
        fun popActions(context: Context): String {
            val file = context.getFileStreamPath(ACTION_FILE)
            if (!file.exists()) return "[]"
            val text = runCatching { file.readText() }.getOrDefault("[]")
            runCatching { file.delete() }
            return text
        }

        private fun appendAction(context: Context, action: JSONObject) {
            val file = context.getFileStreamPath(ACTION_FILE)
            val array = runCatching {
                org.json.JSONArray(if (file.exists()) file.readText() else "[]")
            }.getOrElse { org.json.JSONArray() }
            array.put(action)
            runCatching { file.writeText(array.toString()) }
        }
    }

    private var taskId: String = ""
    private var key: String = ""
    private var handled = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 只有这一页在锁屏上可见，并点亮屏幕；主界面没有这两个属性。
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
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT

        taskId = intent.getStringExtra(EXTRA_TASK_ID).orEmpty()
        key = intent.getStringExtra(EXTRA_KEY).orEmpty()
        val title = intent.getStringExtra(EXTRA_TITLE).orEmpty().ifEmpty { "强提醒" }
        val body = intent.getStringExtra(EXTRA_BODY).orEmpty()

        setContentView(buildContent(title, body))
        startVibration()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // singleTop：连响两次时复用同一个页面，只更新内容。
        taskId = intent.getStringExtra(EXTRA_TASK_ID).orEmpty()
        key = intent.getStringExtra(EXTRA_KEY).orEmpty()
        val title = intent.getStringExtra(EXTRA_TITLE).orEmpty().ifEmpty { "强提醒" }
        val body = intent.getStringExtra(EXTRA_BODY).orEmpty()
        setContentView(buildContent(title, body))
        startVibration()
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    private fun buildContent(title: String, body: String): ViewGroup {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(24), dp(48), dp(24), dp(36))
            setBackgroundColor(Color.parseColor("#0E0E10"))
        }

        val badge = TextView(this).apply {
            text = "提醒"
            setTextColor(Color.parseColor("#8A8A93"))
            textSize = 13f
            letterSpacing = 0.2f
            gravity = Gravity.CENTER
        }
        root.addView(badge)

        val titleView = TextView(this).apply {
            text = title
            setTextColor(Color.WHITE)
            textSize = 30f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            gravity = Gravity.CENTER
            setPadding(0, dp(18), 0, dp(10))
        }
        root.addView(titleView)

        if (body.isNotEmpty()) {
            val bodyView = TextView(this).apply {
                text = body
                setTextColor(Color.parseColor("#B9B9C0"))
                textSize = 16f
                gravity = Gravity.CENTER
                setPadding(0, 0, 0, dp(8))
            }
            root.addView(bodyView)
        }

        val spacer = android.view.View(this)
        root.addView(spacer, LinearLayout.LayoutParams(1, dp(36)))

        val done = Button(this).apply {
            text = "完成"
            textSize = 17f
            isAllCaps = false
            setTextColor(Color.parseColor("#0E0E10"))
            background = rounded(Color.WHITE, dp(16))
            setOnClickListener { finishWith(ACTION_DONE) }
        }
        root.addView(
            done,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(56),
            ),
        )

        val snooze = Button(this).apply {
            text = "稍后 5 分钟"
            textSize = 16f
            isAllCaps = false
            setTextColor(Color.WHITE)
            background = rounded(Color.parseColor("#2A2A30"), dp(16))
            setOnClickListener { finishWith(ACTION_SNOOZE) }
        }
        val snoozeParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            dp(56),
        ).apply { topMargin = dp(12) }
        root.addView(snooze, snoozeParams)

        val close = TextView(this).apply {
            text = "关闭"
            setTextColor(Color.parseColor("#8A8A93"))
            textSize = 14f
            gravity = Gravity.CENTER
            setPadding(0, dp(22), 0, 0)
            setOnClickListener { finish() }
        }
        root.addView(close)

        return root
    }

    private fun rounded(color: Int, radius: Int): GradientDrawable =
        GradientDrawable().apply {
            setColor(color)
            cornerRadius = radius.toFloat()
        }

    /**
     * 用户按了「完成 / 稍后」：把动作记下来，收掉通知，关掉这一页。
     *
     * 真正改任务由 Dart 侧完成——应用被杀掉时这里没有数据库连接，硬写会写出
     * 另一份真相。动作写在文件里，下次启动 / 回到前台立刻执行。
     */
    private fun finishWith(action: String) {
        if (handled) return
        handled = true
        appendAction(
            this,
            JSONObject()
                .put("taskId", taskId)
                .put("action", action)
                .put("minutes", 5)
                .put("at", System.currentTimeMillis()),
        )
        if (key.isNotEmpty()) {
            runCatching {
                val manager =
                    getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.cancel(StrongAlarm.notificationIdFor(key))
            }
        }
        stopVibration()
        finish()
    }

    private fun vibrator(): Vibrator? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }

    /** 和 Flutter 那个全屏页同一段「叫醒」节奏：1.2 秒震、0.4 秒停。 */
    private fun startVibration() {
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

    override fun onDestroy() {
        stopVibration()
        super.onDestroy()
    }
}
