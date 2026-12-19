package app.remindsync.remindsync

import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.app.NotificationCompat
import kotlin.math.roundToInt

/**
 * 锁屏清单的**常驻浮层**。
 *
 * 为什么不是通知？
 *
 * 通知会带系统加的应用图标 / 应用名称，而且默认折叠；用户点名不要这种。
 * 为什么不是 Activity 页面？
 *
 * 页面会盖住锁屏，用户得先关掉它才能操作锁屏。这里用 Service 直接挂一个
 * 不拦截触摸的 `TYPE_APPLICATION_OVERLAY` 窗口：锁屏时钟、解锁手势和其它
 * 通知照常可用；浮层本身不可点、不可划走，只有关掉设置里的开关或解锁 /
 * 灭屏才收起。
 *
 * 平台限制：第三方应用不能把内容画进系统自己的锁屏时钟 / 锁屏小组件层；
 * 常驻浮层是唯一能同时做到「无图标、无应用名、不折叠、不可关、实时更新」
 * 的通用做法（需要「显示在其他应用上层」权限）。系统锁屏小组件需要
 * Android 14+ 且不同 ROM 支持不一致。
 */
class LockCardService : Service() {

    companion object {
        private const val CHANNEL_ID = "lock_card_keepalive"
        private const val NOTIFICATION_ID = 20260905
        private const val ACTION_REFRESH = "app.remindsync.lockcard.OVERLAY_REFRESH"

        fun start(context: Context) {
            val intent = Intent(context, LockCardService::class.java).setAction(ACTION_REFRESH)
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            }
        }

        fun refresh(context: Context) = start(context)

        fun stop(context: Context) {
            runCatching { context.stopService(Intent(context, LockCardService::class.java)) }
        }
    }

    private lateinit var windowManager: WindowManager
    private var overlayView: View? = null
    private var overlayAdded = false

    /**
     * 兜底看门狗：有些 ROM 不派发 USER_PRESENT（或服务刚起来时错过了），
     * 只靠广播会出现「解锁后卡片还赖在桌面」。每 500ms 对一次键盘锁状态，
     * 解锁 / 灭屏立刻收起，亮屏且还锁着再补上。
     */
    private val guardHandler = Handler(Looper.getMainLooper())
    private val guardRunnable = object : Runnable {
        override fun run() {
            val shouldShow = isInteractive() && isLocked()
            if (shouldShow && !overlayAdded) {
                showOverlay()
            } else if (!shouldShow && overlayAdded) {
                hideOverlay()
            }
            guardHandler.postDelayed(this, 500)
        }
    }

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_ON -> {
                    if (isInteractive() && isLocked()) showOverlay() else hideOverlay()
                }
                Intent.ACTION_SCREEN_OFF, Intent.ACTION_USER_PRESENT -> hideOverlay()
            }
        }
    }

    private var registered = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
        startForeground(NOTIFICATION_ID, buildKeepAliveNotification())
        windowManager = getSystemService(WindowManager::class.java)
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(screenReceiver, filter)
        }
        registered = true
        guardHandler.post(guardRunnable)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (isInteractive() && isLocked()) showOverlay() else hideOverlay()
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 用户把应用从最近任务划掉时，常驻服务不应该跟着消失。
        // 先让 notifier 重新 sync（会重新 start service、续心跳闹钟）。
        LockCardNotifier.sync(applicationContext)
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        guardHandler.removeCallbacks(guardRunnable)
        hideOverlay()
        if (registered) {
            runCatching { unregisterReceiver(screenReceiver) }
            registered = false
        }
        super.onDestroy()
    }

    private fun showOverlay() {
        hideOverlay()
        if (overlayAdded) return
        if (!android.provider.Settings.canDrawOverlays(this)) return
        val content = LockCardNotifier.contentOf(this, System.currentTimeMillis())
        val view = buildOverlay(content)
        val params = overlayParams(view)
        runCatching {
            windowManager.addView(view, params)
            overlayView = view
            overlayAdded = true
        }.onFailure {
            overlayAdded = false
            overlayView = null
        }
    }

    private fun hideOverlay() {
        val view = overlayView
        if (view == null) {
            overlayAdded = false
            return
        }
        // 有些 ROM 在解锁动画期间会拒绝一次 removeView。以前无论成功与否都把
        // 引用清掉，结果窗口留在桌面上、服务却以为已经关掉了——用户看到的就是
        // 「锁屏清单挡住了桌面」。移除失败时保留引用，下一次看门狗再删。
        val removed = runCatching { windowManager.removeViewImmediate(view) }.isSuccess
        if (removed || !view.isAttachedToWindow) {
            overlayAdded = false
            overlayView = null
        }
    }

    private fun overlayParams(view: View): WindowManager.LayoutParams {
        val metrics = resources.displayMetrics
        // 先按屏幕宽度量一次，知道卡片有多高，才能让「高低」滑杆到底也不会
        // 把卡片顶出屏幕。窗口本身仍是 MATCH_PARENT / WRAP_CONTENT。
        view.measure(
            View.MeasureSpec.makeMeasureSpec(metrics.widthPixels, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
        )
        val cardHeight = view.measuredHeight
        val topGuard = dp(180)
        val bottomGuard = dp(24)
        val available = (metrics.heightPixels - topGuard - cardHeight - bottomGuard)
            .coerceAtLeast(0)
        val offset = LockCardNotifier.offsetOf(this)
        val y = topGuard + (available * offset / 100f).toInt()

        return WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP
            this.y = y
        }
    }

    private fun buildOverlay(content: LockCardNotifier.CardContent): View {
        val style = LockCardNotifier.styleOf(this)
        val appDark = LockCardNotifier.isDarkStyle(this)
        val dark = when (style) {
            "light" -> false
            "dark" -> true
            else -> appDark
        }
        val ink = Color.parseColor(if (dark) "#F2F2F2" else "#151515")
        val dim = Color.parseColor(if (dark) "#B5B5B5" else "#6B6B6B")
        val accent = Color.parseColor("#F0A020")

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18), dp(14), dp(18), dp(14))
            background = backgroundDrawable(
                style = style,
                dark = dark,
                opacity = LockCardNotifier.opacityOf(this@LockCardService),
                radius = LockCardNotifier.radiusOf(this@LockCardService),
            )
        }
        addText(card, LockCardNotifier.titleOf(this), 12f, dim, bold = true, topMargin = 0)

        if (content.overdue.isNotEmpty()) {
            addText(
                card,
                LockCardNotifier.stringOf(this, "overdue", "最近逾期"),
                11.5f,
                dim,
                bold = false,
                topMargin = 8,
            )
            for (row in content.overdue) card.addView(rowView(row, ink, dim, accent))
        }
        if (content.today.isNotEmpty()) {
            addText(
                card,
                LockCardNotifier.stringOf(this, "today", "今天还剩"),
                11.5f,
                dim,
                bold = false,
                topMargin = if (content.overdue.isEmpty()) 8 else 3,
            )
            for (row in content.today) card.addView(rowView(row, ink, dim, accent))
        }
        if (content.overdue.isEmpty() && content.today.isEmpty()) {
            addText(
                card,
                LockCardNotifier.stringOf(this, "empty", "今天没有待办"),
                13f,
                dim,
                bold = false,
                topMargin = 8,
            )
        }

        return FrameLayout(this).apply {
            setPadding(dp(14), 0, dp(14), 0)
            addView(
                card,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                ),
            )
        }
    }

    private fun addText(
        parent: LinearLayout,
        text: String,
        size: Float,
        color: Int,
        bold: Boolean,
        topMargin: Int,
    ) {
        val view = TextView(this).apply {
            this.text = text
            setTextSize(TypedValue.COMPLEX_UNIT_SP, size)
            setTextColor(color)
            if (bold) setTypeface(typeface, Typeface.BOLD)
            maxLines = 1
        }
        parent.addView(
            view,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { this.topMargin = dp(topMargin) },
        )
    }

    private fun rowView(
        row: LockCardNotifier.CardRow,
        ink: Int,
        dim: Int,
        accent: Int,
    ): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(5), 0, dp(5))
        }
        val bar = View(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(3).toFloat()
                setColor(row.barColor)
            }
        }
        root.addView(
            bar,
            LinearLayout.LayoutParams(dp(6), dp(24)).apply { marginEnd = dp(10) },
        )
        val titleColor = if (row.highlight) accent else ink
        val timeColor = if (row.highlight) accent else dim
        val title = TextView(this).apply {
            text = row.title
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTextColor(titleColor)
            setTypeface(typeface, Typeface.BOLD)
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        root.addView(
            title,
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )
        val time = TextView(this).apply {
            text = row.time
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setTextColor(timeColor)
            maxLines = 1
        }
        root.addView(
            time,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { marginStart = dp(10) },
        )
        return root
    }

    private fun backgroundDrawable(style: String, dark: Boolean, opacity: Int, radius: Int): GradientDrawable {
        val base = when (style) {
            "light" -> 0xFFF7F7F5.toInt()
            "dark" -> 0xFF1F1F1F.toInt()
            "glass" -> if (dark) 0xFF1A1A1A.toInt() else 0xFFFFFFFF.toInt()
            "none" -> Color.TRANSPARENT
            else -> if (dark) 0xFF1F1F1F.toInt() else 0xFFF7F7F5.toInt()
        }
        val baseAlpha = if (style == "glass") 0.65f else 1f
        val alphaValue = (opacity / 100f * baseAlpha * 255f).roundToInt().coerceIn(0, 255)
        val color = Color.argb(
            alphaValue,
            Color.red(base),
            Color.green(base),
            Color.blue(base),
        )
        val border = if (dark) Color.parseColor("#3A3A3A") else Color.parseColor("#E2E2E2")
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(radius).toFloat()
            setColor(color)
            if (style != "none") {
                setStroke(dp(1), border)
            }
        }
    }

    private fun isLocked(): Boolean {
        val keyguard = getSystemService(KeyguardManager::class.java) ?: return false
        return keyguard.isKeyguardLocked
    }

    private fun isInteractive(): Boolean {
        val power = getSystemService(android.os.PowerManager::class.java) ?: return false
        return power.isInteractive
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "锁屏清单常驻显示",
            NotificationManager.IMPORTANCE_MIN,
        ).apply {
            description = "让锁屏清单常驻在锁屏上"
            lockscreenVisibility = NotificationCompat.VISIBILITY_SECRET
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildKeepAliveNotification(): Notification {
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setContentTitle("锁屏清单")
            .setContentText("正在锁屏上常驻显示")
            .setContentIntent(open)
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            // 这条只是前台服务的“正在运行”标识，锁屏上不显示。
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .build()
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()
}
