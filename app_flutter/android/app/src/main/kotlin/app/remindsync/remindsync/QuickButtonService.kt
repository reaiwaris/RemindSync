package app.remindsync.remindsync

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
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
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 手机边缘的悬浮快捷按钮。
 *
 * 这是独立于锁屏清单的常驻悬浮窗：拖动时是圆球，松手吸附左右边缘后变成
 * 一张小「便签」；点一下打开不经过应用的弹窗，返回键或右上角 × 关闭。
 * 需要「显示在其他应用上层」权限。
 */
class QuickButtonService : Service() {
    companion object {
        private const val CHANNEL_ID = "quick_button_keepalive"
        private const val NOTIFICATION_ID = 20261220
        private const val PREFS = "remindsync_quickbutton"
        private const val KEY_PAYLOAD = "payload"
        private const val KEY_EDGE = "edge"
        private const val KEY_Y = "y"
        private const val ACTION_OPEN = "app.remindsync.quickbutton.OPEN"

        fun update(context: Context, payload: String) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putString(KEY_PAYLOAD, payload).apply()
            start(context)
        }

        fun resume(context: Context) {
            val payload = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(KEY_PAYLOAD, null)
            if (payload != null) start(context)
        }

        fun cancel(context: Context) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().remove(KEY_PAYLOAD).apply()
            stop(context)
        }

        fun start(context: Context) {
            val intent = Intent(context, QuickButtonService::class.java).setAction(ACTION_OPEN)
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            }
        }

        fun stop(context: Context) {
            runCatching { context.stopService(Intent(context, QuickButtonService::class.java)) }
        }
    }

    private lateinit var windowManager: WindowManager
    private var buttonView: View? = null
    private var buttonParams: WindowManager.LayoutParams? = null
    private var popupView: View? = null
    private var payload = JSONObject()
    private var edge = "right"
    private var dragging = false
    private var downRawX = 0f
    private var downRawY = 0f
    private var startX = 0
    private var startY = 0
    private var lastTapAt = 0L
    private val main = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
        startForeground(NOTIFICATION_ID, buildNotification())
        windowManager = getSystemService(WindowManager::class.java)
        payload = readPayload()
        if (payload.length() == 0 || !canOverlay()) {
            stopSelf()
            return
        }
        showButton()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        payload = readPayload()
        if (payload.length() == 0 || !canOverlay()) {
            stopSelf()
            return START_NOT_STICKY
        }
        // 数据刷新时把弹窗收起来，下一次点击用新数据重新画。
        if (popupView != null) hidePopup()
        if (buttonView == null) showButton() else refreshButtonVisual()
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 划掉最近任务时，按钮仍应该留在屏幕上。
        resume(applicationContext)
        super.onTaskRemoved(rootIntent)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        hidePopup()
        val params = buttonParams ?: return
        val metrics = resources.displayMetrics
        val w = params.width
        val h = params.height
        params.x = if (edge == "left") 0 else (metrics.widthPixels - w).coerceAtLeast(0)
        params.y = params.y.coerceIn(0, maxY(params.height))
        buttonView?.let { runCatching { windowManager.updateViewLayout(it, params) } }
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        hidePopup()
        removeButton()
        super.onDestroy()
    }

    private fun readPayload(): JSONObject {
        val raw = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_PAYLOAD, null) ?: return JSONObject()
        return runCatching { JSONObject(raw) }.getOrElse { JSONObject() }
    }

    private fun canOverlay(): Boolean = android.provider.Settings.canDrawOverlays(this)

    private fun showButton() {
        if (buttonView != null || !canOverlay()) return
        val metrics = resources.displayMetrics
        edge = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_EDGE, "right") ?: "right"
        val view = buildButton()
        val w = buttonWidth(false)
        val h = buttonHeight(false)
        val params = WindowManager.LayoutParams(
            w,
            h,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = if (edge == "left") 0 else (metrics.widthPixels - w).coerceAtLeast(0)
            y = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getInt(KEY_Y, metrics.heightPixels / 3)
                .coerceIn(0, maxY(h))
        }
        runCatching {
            windowManager.addView(view, params)
            buttonView = view
            buttonParams = params
            view.setOnTouchListener(buttonTouch())
        }.onFailure {
            buttonView = null
            buttonParams = null
        }
    }

    private fun removeButton() {
        val view = buttonView ?: return
        runCatching { windowManager.removeViewImmediate(view) }
        buttonView = null
        buttonParams = null
    }

    private fun buttonWidth(note: Boolean): Int = dp(if (note) 46 else 52)
    private fun buttonHeight(note: Boolean): Int = dp(if (note) 58 else 52)

    private fun buildButton(): View {
        return FrameLayout(this).apply {
            addView(
                ImageView(this@QuickButtonService).apply {
                    setImageResource(R.drawable.ic_quick_check)
                    scaleType = ImageView.ScaleType.CENTER_INSIDE
                    setPadding(dp(11), dp(11), dp(11), dp(11))
                },
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT,
                ),
            )
            background = buttonBackground(note = true)
        }
    }

    private fun buttonBackground(note: Boolean): GradientDrawable {
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = if (note) dp(14).toFloat() else dp(26).toFloat()
            setColor(Color.parseColor("#242422"))
            setStroke(dp(1), Color.parseColor("#3A3A37"))
        }
    }

    private fun buttonTouch(): View.OnTouchListener {
        val slop = ViewConfiguration.get(this).scaledTouchSlop
        return View.OnTouchListener { view, event ->
            val params = buttonParams ?: return@OnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downRawX = event.rawX
                    downRawY = event.rawY
                    startX = params.x
                    startY = params.y
                    dragging = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downRawX
                    val dy = event.rawY - downRawY
                    if (!dragging && (abs(dx) > slop || abs(dy) > slop)) {
                        dragging = true
                        val cx = params.x + params.width / 2
                        val cy = params.y + params.height / 2
                        params.width = buttonWidth(false)
                        params.height = buttonHeight(false)
                        params.x = cx - params.width / 2
                        params.y = cy - params.height / 2
                        view.background = buttonBackground(note = false)
                        clampDrag(params)
                        // 形态变化后以当前位置为新的拖动起点，避免手指一动就跳。
                        startX = params.x
                        startY = params.y
                        downRawX = event.rawX
                        downRawY = event.rawY
                    }
                    if (dragging) {
                        params.x = startX + (event.rawX - downRawX).toInt()
                        params.y = startY + (event.rawY - downRawY).toInt()
                        // 拖动时球比便签宽，按当前的球宽算边界。
                        if (params.width != buttonWidth(false)) {
                            params.width = buttonWidth(false)
                            params.height = buttonHeight(false)
                            view.background = buttonBackground(note = false)
                        }
                        clampDrag(params)
                        runCatching { windowManager.updateViewLayout(view, params) }
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (dragging) {
                        dragging = false
                        snapToEdge(params)
                        runCatching { windowManager.updateViewLayout(view, params) }
                        savePosition(params)
                    } else if (event.actionMasked == MotionEvent.ACTION_UP) {
                        val now = System.currentTimeMillis()
                        if (now - lastTapAt > 250) {
                            lastTapAt = now
                            togglePopup()
                        }
                    }
                    true
                }
                else -> false
            }
        }
    }

    private fun clampDrag(params: WindowManager.LayoutParams) {
        val metrics = resources.displayMetrics
        params.x = params.x.coerceIn(0, (metrics.widthPixels - params.width).coerceAtLeast(0))
        params.y = params.y.coerceIn(0, maxY(params.height))
    }

    private fun maxY(height: Int): Int {
        val h = resources.displayMetrics.heightPixels
        // 底部 1/8 是禁止区域，按钮不能压进去。
        return (h - h / 8 - height).coerceAtLeast(0)
    }

    private fun snapToEdge(params: WindowManager.LayoutParams) {
        val metrics = resources.displayMetrics
        val center = params.x + params.width / 2
        edge = if (center < metrics.widthPixels / 2) "left" else "right"
        params.width = buttonWidth(true)
        params.height = buttonHeight(true)
        params.x = if (edge == "left") 0 else (metrics.widthPixels - params.width).coerceAtLeast(0)
        params.y = params.y.coerceIn(0, maxY(params.height))
        buttonView?.background = buttonBackground(note = true)
    }

    private fun savePosition(params: WindowManager.LayoutParams) {
        getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(KEY_EDGE, edge)
            .putInt(KEY_Y, params.y)
            .apply()
    }

    private fun refreshButtonVisual() {
        val params = buttonParams ?: return
        val view = buttonView ?: return
        if (!dragging) {
            params.width = buttonWidth(true)
            params.height = buttonHeight(true)
            params.x = if (edge == "left") 0
            else (resources.displayMetrics.widthPixels - params.width).coerceAtLeast(0)
            params.y = params.y.coerceIn(0, maxY(params.height))
            view.background = buttonBackground(note = true)
            runCatching { windowManager.updateViewLayout(view, params) }
        }
    }

    private fun togglePopup() {
        if (popupView != null) hidePopup() else showPopup()
    }

    private fun showPopup() {
        if (popupView != null || buttonView == null) return
        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.argb(125, 0, 0, 0))
            isFocusable = true
            isFocusableInTouchMode = true
            descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
            setOnKeyListener { _, keyCode, event ->
                if (event.action == KeyEvent.ACTION_UP &&
                    (keyCode == KeyEvent.KEYCODE_BACK || keyCode == KeyEvent.KEYCODE_ESCAPE)
                ) {
                    hidePopup()
                    true
                } else {
                    keyCode == KeyEvent.KEYCODE_BACK || keyCode == KeyEvent.KEYCODE_ESCAPE
                }
            }
        }
        val scroll = ScrollView(this).apply {
            isFillViewport = true
            clipToPadding = false
            setPadding(dp(20), dp(28), dp(20), dp(28))
        }
        val center = FrameLayout(this).apply {
            minimumHeight = (resources.displayMetrics.heightPixels - dp(56)).coerceAtLeast(0)
        }
        val card = buildPopupCard()
        center.addView(
            card,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            ),
        )
        scroll.addView(
            center,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        root.addView(
            scroll,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            softInputMode = WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN
        }
        runCatching {
            windowManager.addView(root, params)
            popupView = root
            root.requestFocus()
            root.setOnClickListener { hidePopup() }
        }.onFailure {
            popupView = null
        }
    }

    private fun hidePopup() {
        val view = popupView ?: return
        runCatching { windowManager.removeViewImmediate(view) }
        popupView = null
    }

    private fun buildPopupCard(): View {
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(14), dp(16), dp(16))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(24).toFloat()
                setColor(Color.parseColor("#1F1F1F"))
                setStroke(dp(1), Color.parseColor("#3A3A37"))
            }
        }
        val strings = payload.optJSONObject("strings") ?: JSONObject()
        val today = payload.optJSONArray("today") ?: JSONArray()
        val overdue = payload.optJSONArray("overdue") ?: JSONArray()
        val ink = Color.parseColor("#F2F2F2")
        val dim = Color.parseColor("#9A9A9A")
        val accent = Color.parseColor("#F0A020")

        // 右上角关闭：有些 ROM 不把返回键交给悬浮窗，这个按钮是兜底。
        val head = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(28)
        }
        head.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
        head.addView(
            TextView(this).apply {
                text = "×"
                textSize = 21f
                setTextColor(dim)
                setPadding(dp(8), 0, dp(4), 0)
                setOnClickListener { hidePopup() }
            },
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        card.addView(head)

        if (overdue.length() > 0) {
            addSectionLabel(card, strings.optString("overdue", "逾期"), dim)
            addRows(card, overdue, ink, dim, accent, overdue = true)
        }
        if (today.length() > 0) {
            addSectionLabel(card, strings.optString("today", "今天"), dim)
            addRows(card, today, ink, dim, accent, overdue = false)
        }
        if (overdue.length() == 0 && today.length() == 0) {
            addText(
                card,
                strings.optString("empty", "今天没有待办"),
                14f,
                dim,
                bold = false,
                topMargin = 12,
            )
        }
        return card
    }

    private fun addSectionLabel(parent: LinearLayout, text: String, color: Int) {
        val label = TextView(this).apply {
            this.text = text
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setTextColor(color)
            setTypeface(typeface, Typeface.BOLD)
        }
        parent.addView(
            label,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { topMargin = dp(6); bottomMargin = dp(2) },
        )
    }

    private fun addRows(
        parent: LinearLayout,
        rows: JSONArray,
        ink: Int,
        dim: Int,
        accent: Int,
        overdue: Boolean,
    ) {
        for (i in 0 until rows.length()) {
            val row = rows.optJSONObject(i) ?: continue
            parent.addView(rowView(row, ink, dim, accent, overdue))
        }
    }

    private fun rowView(
        row: JSONObject,
        ink: Int,
        dim: Int,
        accent: Int,
        sectionOverdue: Boolean,
    ): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(6), 0, dp(6))
        }
        val colorText = if (sectionOverdue || row.optBoolean("overdue")) accent else ink
        val colorTime = if (sectionOverdue || row.optBoolean("overdue")) accent else dim
        val bar = View(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(3).toFloat()
                setColor(priorityColor(row.optString("priorityColor")))
            }
        }
        root.addView(bar, LinearLayout.LayoutParams(dp(6), dp(24)).apply { marginEnd = dp(10) })
        root.addView(
            TextView(this).apply {
                text = row.optString("title")
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
                setTextColor(colorText)
                setTypeface(typeface, Typeface.BOLD)
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
            },
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )
        root.addView(
            TextView(this).apply {
                text = row.optString("clock")
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                setTextColor(colorTime)
                setTypeface(typeface, Typeface.BOLD)
                maxLines = 1
            },
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { marginStart = dp(10) },
        )
        return root
    }

    private fun priorityColor(raw: String): Int {
        return if (raw.startsWith("#") && raw.length == 7) {
            runCatching { Color.parseColor(raw) }.getOrElse { Color.parseColor("#C9C9C9") }
        } else {
            Color.parseColor("#C9C9C9")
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

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "悬浮快捷按钮",
            NotificationManager.IMPORTANCE_MIN,
        ).apply {
            description = "让今天与逾期的快捷按钮常驻在屏幕边缘"
            lockscreenVisibility = NotificationCompat.VISIBILITY_SECRET
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification {
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setContentTitle("悬浮快捷按钮")
            .setContentText("点击查看今天与逾期")
            .setContentIntent(open)
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .build()
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()
}

/** 开机 / 应用升级后把仍在使用的快捷按钮拉起来。 */
class QuickButtonBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED ||
            intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            if (android.provider.Settings.canDrawOverlays(context)) {
                QuickButtonService.resume(context)
            }
        }
    }
}
