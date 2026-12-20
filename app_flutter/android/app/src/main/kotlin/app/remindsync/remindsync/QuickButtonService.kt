package app.remindsync.remindsync

import android.app.AlarmManager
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
import android.os.SystemClock
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.WindowInsets
import android.view.animation.AccelerateInterpolator
import android.view.animation.DecelerateInterpolator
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
        const val ACTION_KEEP_ALIVE = "app.remindsync.quickbutton.KEEP_ALIVE"
        private const val REQUEST_KEEP_ALIVE = 20261221
        private const val COMPLETIONS_FILE = "pending_quick_completions.json"

        /** MainActivity 装上：原生完成/添加后让 Flutter 读队列并刷新。 */
        @Volatile
        var dartRefresh: (() -> Unit)? = null

        fun requestDartRefresh() {
            dartRefresh?.invoke()
        }

        fun enqueueCompletion(context: Context, id: String) {
            if (id.isEmpty()) return
            val file = java.io.File(context.filesDir, COMPLETIONS_FILE)
            val array = JSONArray()
            if (file.exists()) {
                runCatching {
                    val old = JSONArray(file.readText())
                    for (i in 0 until old.length()) array.put(old.get(i))
                }
            }
            array.put(id)
            runCatching { file.writeText(array.toString()) }
        }

        fun update(context: Context, payload: String) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().putString(KEY_PAYLOAD, payload).apply()
            start(context)
            scheduleKeepAlive(context)
        }

        fun resume(context: Context) {
            val payload = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(KEY_PAYLOAD, null)
            if (payload != null) {
                start(context)
                scheduleKeepAlive(context)
            }
        }

        fun cancel(context: Context) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().remove(KEY_PAYLOAD).apply()
            cancelKeepAlive(context)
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

        /** 开关打开后每 15 分钟自检一次；ROM 清掉进程也能把悬浮按钮拉回来。 */
        private fun scheduleKeepAlive(context: Context) {
            val manager = context.getSystemService(AlarmManager::class.java) ?: return
            val intent = Intent(context, QuickButtonBootReceiver::class.java).setAction(ACTION_KEEP_ALIVE)
            val pending = PendingIntent.getBroadcast(
                context,
                REQUEST_KEEP_ALIVE,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            runCatching {
                manager.setInexactRepeating(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    SystemClock.elapsedRealtime() + 15 * 60 * 1000L,
                    15 * 60 * 1000L,
                    pending,
                )
            }
        }

        private fun cancelKeepAlive(context: Context) {
            val manager = context.getSystemService(AlarmManager::class.java) ?: return
            val intent = Intent(context, QuickButtonBootReceiver::class.java).setAction(ACTION_KEEP_ALIVE)
            val pending = PendingIntent.getBroadcast(
                context,
                REQUEST_KEEP_ALIVE,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            runCatching { manager.cancel(pending) }
        }

        fun stop(context: Context) {
            runCatching { context.stopService(Intent(context, QuickButtonService::class.java)) }
        }
    }

    private lateinit var windowManager: WindowManager
    private var buttonView: View? = null
    private var buttonParams: WindowManager.LayoutParams? = null
    private var popupRoot: FrameLayout? = null
    private var popupScrim: View? = null
    private var popupSheet: LinearLayout? = null
    private var popupContent: LinearLayout? = null
    private var popupHeight = 0
    private var popupMinHeight = 0
    private var popupMaxHeight = 0
    private var popupDark = true
    private var popupClosing = false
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
        if (popupRoot != null) {
            refreshPopupContent()
        } else if (buttonView == null) {
            showButton()
        } else {
            refreshButtonVisual()
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 划掉最近任务时，按钮仍应该留在屏幕上。
        resume(applicationContext)
        super.onTaskRemoved(rootIntent)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        hidePopup(restoreButton = true, animate = false)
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
        hidePopup(restoreButton = false, animate = false)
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
            view.alpha = 0f
            view.scaleX = 0.82f
            view.scaleY = 0.82f
            view.animate()
                .alpha(1f)
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(220)
                .setInterpolator(DecelerateInterpolator())
                .start()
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
            if (note) {
                val r = dp(14).toFloat()
                cornerRadii = if (edge == "right") {
                    floatArrayOf(r, r, 0f, 0f, 0f, 0f, r, r)
                } else {
                    floatArrayOf(0f, 0f, r, r, r, r, 0f, 0f)
                }
            } else {
                cornerRadius = dp(26).toFloat()
            }
            setColor(Color.parseColor("#242422"))
            setStroke(dp(1), Color.parseColor("#3A3A37"))
        }
    }

    private fun hideButtonForPopup() {
        val view = buttonView ?: return
        view.animate().cancel()
        view.visibility = View.INVISIBLE
    }

    private fun showButtonAnimated() {
        if (popupRoot != null) return
        val view = buttonView ?: return
        view.animate().cancel()
        view.visibility = View.VISIBLE
        view.alpha = 0f
        view.scaleX = 0.82f
        view.scaleY = 0.82f
        view.animate()
            .alpha(1f)
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(220)
            .setInterpolator(DecelerateInterpolator())
            .start()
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
        if (popupRoot != null) hidePopup() else showPopup()
    }

    private fun sheetHeightMax(): Int {
        val h = resources.displayMetrics.heightPixels
        val top = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val wm = getSystemService(WindowManager::class.java)
            val insets = wm.currentWindowMetrics.windowInsets
            insets.getInsets(WindowInsets.Type.statusBars() or WindowInsets.Type.displayCutout()).top
        } else {
            val id = resources.getIdentifier("status_bar_height", "dimen", "android")
            if (id > 0) resources.getDimensionPixelSize(id) else dp(24)
        }
        return (h - top - dp(8)).coerceAtLeast(h / 2)
    }

    private fun showPopup() {
        if (popupRoot != null || popupClosing || buttonView == null) return
        popupDark = payload.optBoolean("dark", true)
        val dark = popupDark
        val metrics = resources.displayMetrics
        val minHeight = metrics.heightPixels / 2
        val maxHeight = sheetHeightMax()
        popupMinHeight = minHeight
        popupMaxHeight = maxHeight
        popupHeight = maxHeight
        hideButtonForPopup()

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
            isFocusable = true
            isFocusableInTouchMode = true
            descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
            setOnKeyListener { _, keyCode, event ->
                val back = keyCode == KeyEvent.KEYCODE_BACK || keyCode == KeyEvent.KEYCODE_ESCAPE
                if (back && event.action == KeyEvent.ACTION_UP) hidePopup()
                back
            }
        }

        val scrim = View(this).apply {
            setBackgroundColor(Color.argb(150, 0, 0, 0))
            alpha = 0f
        }
        root.addView(scrim, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        ))

        val sheet = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = popupSheetBackground(dark)
            elevation = dp(12).toFloat()
        }

        val handleHost = FrameLayout(this).apply {
            minimumHeight = dp(34)
            setOnTouchListener(sheetDrag())
        }
        val pill = View(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(3).toFloat()
                setColor(if (dark) 0xFFE6E6E6.toInt() else 0xFF666666.toInt())
            }
        }
        handleHost.addView(
            pill,
            FrameLayout.LayoutParams(dp(42), dp(5), Gravity.CENTER),
        )
        sheet.addView(
            handleHost,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(34),
            ),
        )

        val contentHost = FrameLayout(this)
        val scroll = ScrollView(this).apply {
            isFillViewport = false
            clipToPadding = false
            setPadding(dp(18), 0, dp(18), dp(92))
            isFocusable = false
        }
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }
        popupContent = content
        populatePopupContent(content)
        scroll.addView(
            content,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        contentHost.addView(
            scroll,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )

        val plus = TextView(this).apply {
            text = "+"
            textSize = 28f
            gravity = Gravity.CENTER
            setTextColor(if (dark) Color.WHITE else Color.BLACK)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(if (dark) 0xFF242422.toInt() else 0xFFFFFFFF.toInt())
                setStroke(dp(1), if (dark) 0xFF3A3A37.toInt() else 0xFFDADADA.toInt())
            }
            elevation = dp(6).toFloat()
            contentDescription = "添加待办"
            setOnClickListener { openAddOverlay() }
        }
        contentHost.addView(
            plus,
            FrameLayout.LayoutParams(
                dp(52),
                dp(52),
                Gravity.BOTTOM or Gravity.END,
            ).apply {
                marginEnd = dp(16)
                bottomMargin = dp(16)
            },
        )
        sheet.addView(
            contentHost,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                0,
                1f,
            ),
        )

        val sheetParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            popupHeight,
            Gravity.BOTTOM,
        )
        root.addView(sheet, sheetParams)
        popupRoot = root
        popupScrim = scrim
        popupSheet = sheet
        popupClosing = false
        sheet.translationY = popupHeight.toFloat()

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
            root.requestFocus()
            sheet.animate()
                .translationY(0f)
                .setDuration(320)
                .setInterpolator(DecelerateInterpolator())
                .start()
            scrim.animate().alpha(1f).setDuration(220).start()
        }.onFailure {
            popupRoot = null
            popupScrim = null
            popupSheet = null
            popupContent = null
            showButtonAnimated()
        }
    }

    private fun hidePopup(restoreButton: Boolean = true, animate: Boolean = true) {
        val root = popupRoot ?: return
        val sheet = popupSheet
        val scrim = popupScrim
        popupRoot = null
        popupSheet = null
        popupScrim = null
        popupContent = null
        popupClosing = true
        if (!animate || sheet == null) {
            runCatching { windowManager.removeViewImmediate(root) }
            popupClosing = false
            if (restoreButton) showButtonAnimated()
            return
        }
        sheet.animate()
            .translationY(sheet.height.toFloat().coerceAtLeast(popupHeight.toFloat()))
            .setDuration(250)
            .setInterpolator(AccelerateInterpolator())
            .withEndAction {
                runCatching { windowManager.removeViewImmediate(root) }
                popupClosing = false
                if (restoreButton) showButtonAnimated()
            }
            .start()
        scrim?.animate()?.alpha(0f)?.setDuration(180)?.start()
    }

    private fun refreshPopupContent() {
        if (popupRoot == null || popupClosing) return
        val content = popupContent ?: return
        populatePopupContent(content)
    }

    private fun populatePopupContent(parent: LinearLayout) {
        parent.removeAllViews()
        val dark = popupDark
        val ink = if (dark) 0xFFF2F2F2.toInt() else 0xFF0A0A0A.toInt()
        val dim = if (dark) 0xFF9A9A9A.toInt() else 0xFF8A8A8A.toInt()
        val accent = 0xFFF0A020.toInt()
        val strings = payload.optJSONObject("strings") ?: JSONObject()
        val overdue = payload.optJSONArray("overdue") ?: JSONArray()
        val today = payload.optJSONArray("today") ?: JSONArray()

        if (overdue.length() > 0) {
            addSectionLabel(parent, strings.optString("overdue", "逾期"), ink)
            for (i in 0 until overdue.length()) {
                val row = overdue.optJSONObject(i) ?: continue
                parent.addView(taskCard(row, dark, overdue = true, ink = ink, dim = dim, accent = accent))
            }
        }
        if (today.length() > 0) {
            addSectionLabel(
                parent,
                strings.optString("next", "接下来"),
                ink,
            )
            for (i in 0 until today.length()) {
                val row = today.optJSONObject(i) ?: continue
                parent.addView(taskCard(row, dark, overdue = false, ink = ink, dim = dim, accent = accent))
            }
        }
        if (overdue.length() == 0 && today.length() == 0) {
            addText(
                parent,
                strings.optString("empty", "今天没有待办"),
                14f,
                dim,
                bold = false,
                topMargin = 18,
            )
        }
    }

    private fun taskCard(
        row: JSONObject,
        dark: Boolean,
        overdue: Boolean,
        ink: Int,
        dim: Int,
        accent: Int,
    ): View {
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(12), dp(12), dp(12))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(16).toFloat()
                setColor(if (dark) 0xFF1A1A1A.toInt() else 0xFFF7F7F5.toInt())
                setStroke(dp(1), if (dark) 0xFF343432.toInt() else 0xFFEDEDEA.toInt())
            }
        }
        val bar = View(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(4).toFloat()
                setColor(priorityColor(row.optString("priorityColor")))
            }
        }
        card.addView(bar, LinearLayout.LayoutParams(dp(7), dp(44)).apply { marginEnd = dp(12) })

        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }
        card.addView(
            body,
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )
        body.addView(
            TextView(this).apply {
                text = row.optString("title")
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
                setTextColor(ink)
                setTypeface(typeface, Typeface.BOLD)
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
            },
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        val meta = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(4), 0, 0)
        }
        val isOverdue = overdue || row.optBoolean("overdue")
        val metaColor = if (isOverdue) accent else dim
        if (isOverdue) {
            meta.addView(
                ImageView(this).apply {
                    setImageResource(R.drawable.ic_widget_warning)
                    setColorFilter(accent)
                },
                LinearLayout.LayoutParams(dp(14), dp(14)).apply { marginEnd = dp(4) },
            )
        }
        meta.addView(
            TextView(this).apply {
                text = row.optString("clock")
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
                setTextColor(metaColor)
                setTypeface(typeface, Typeface.NORMAL)
            },
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        if (row.optInt("count", 0) > 0) {
            val strong = row.optBoolean("strong", false)
            meta.addView(
                ImageView(this).apply {
                    setImageResource(R.drawable.ic_widget_bell)
                    setColorFilter(if (strong) 0xFFE5484D.toInt() else dim)
                },
                LinearLayout.LayoutParams(dp(14), dp(14)).apply { marginStart = dp(6) },
            )
        }
        body.addView(
            meta,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        val id = row.optString("id")
        val swipe = SwipeCompleteLayout(id) { completedId ->
            completeFromPopup(completedId)
        }
        swipe.addView(
            card,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        return swipe.also {
            it.layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { bottomMargin = dp(10) }
        }
    }

    private fun completeFromPopup(id: String) {
        if (id.isEmpty()) return
        enqueueCompletion(this, id)
        removeFromPayload(id)
        requestDartRefresh()
    }

    private fun removeFromPayload(id: String) {
        for (key in arrayOf("today", "overdue")) {
            val old = payload.optJSONArray(key) ?: continue
            val next = JSONArray()
            for (i in 0 until old.length()) {
                val row = old.optJSONObject(i) ?: continue
                if (row.optString("id") == id) continue
                next.put(row)
            }
            payload.put(key, next)
        }
        getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(KEY_PAYLOAD, payload.toString())
            .apply()
    }

    private fun openAddOverlay() {
        hidePopup(restoreButton = false)
        QuickAddOverlay.showNew(this) {
            showButtonAnimated()
        }
    }

    private fun addSectionLabel(parent: LinearLayout, text: String, color: Int) {
        val label = TextView(this).apply {
            this.text = text
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
            setTextColor(color)
            setTypeface(typeface, Typeface.BOLD)
        }
        parent.addView(
            label,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { topMargin = dp(8); bottomMargin = dp(10) },
        )
    }

    private fun popupSheetBackground(dark: Boolean): GradientDrawable {
        val sheetColor = if (dark) 0xFF0D0D0D.toInt() else 0xFFFFFFFF.toInt()
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadii = floatArrayOf(
                dp(28).toFloat(), dp(28).toFloat(),
                dp(28).toFloat(), dp(28).toFloat(),
                0f, 0f,
                0f, 0f,
            )
            setColor(sheetColor)
        }
    }

    /** 顶部滑杆：上下拖动改高度，拖过最低高度再往下松手就关闭。 */
    private fun sheetDrag(): View.OnTouchListener {
        val slop = ViewConfiguration.get(this).scaledTouchSlop
        var startY = 0f
        var startHeight = 0
        var moved = false
        var closeOnRelease = false
        return View.OnTouchListener { _, event ->
            val sheet = popupSheet ?: return@OnTouchListener false
            val params = sheet.layoutParams as? FrameLayout.LayoutParams
                ?: return@OnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    startY = event.rawY
                    startHeight = sheet.height
                    moved = false
                    closeOnRelease = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dy = event.rawY - startY
                    if (abs(dy) > slop) moved = true
                    if (moved) {
                        val desired = (startHeight - dy.toInt())
                        closeOnRelease = desired < popupMinHeight - dp(32)
                        params.height = desired.coerceIn(popupMinHeight, popupMaxHeight)
                        popupHeight = params.height
                        sheet.layoutParams = params
                        sheet.requestLayout()
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (closeOnRelease) hidePopup()
                    else if (moved) {
                        params.height = params.height.coerceIn(popupMinHeight, popupMaxHeight)
                        popupHeight = params.height
                        sheet.layoutParams = params
                    }
                    true
                }
                else -> false
            }
        }
    }

    /** 任务卡向右滑动完成：只接受横向右滑，竖向仍交给弹窗滚动。 */
    private inner class SwipeCompleteLayout(
        private val taskId: String,
        private val onCompleted: (String) -> Unit,
    ) : FrameLayout(this@QuickButtonService) {
        private var downX = 0f
        private var downY = 0f
        private val slop = ViewConfiguration.get(context).scaledTouchSlop
        private var swiping = false

        override fun onInterceptTouchEvent(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    swiping = false
                    return false
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downX
                    val dy = abs(event.rawY - downY)
                    if (dx > slop && dx > dy * 1.4f) {
                        swiping = true
                        return true
                    }
                }
            }
            return false
        }

        override fun onTouchEvent(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> return true
                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.rawX - downX).coerceAtLeast(0f)
                    translationX = dx
                    alpha = 1f - (dx / (width.coerceAtLeast(1) * 2.4f)).coerceIn(0f, 0.25f)
                    return true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    val finish = event.actionMasked == MotionEvent.ACTION_UP &&
                        translationX > width * 0.3f
                    if (finish) {
                        animate()
                            .translationX(width.toFloat())
                            .alpha(0f)
                            .setDuration(190)
                            .withEndAction {
                                onCompleted(taskId)
                                (parent as? ViewGroup)?.removeView(this)
                            }
                            .start()
                    } else {
                        animate()
                            .translationX(0f)
                            .alpha(1f)
                            .setDuration(150)
                            .start()
                    }
                    return true
                }
            }
            return super.onTouchEvent(event)
        }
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
            intent.action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            intent.action == QuickButtonService.ACTION_KEEP_ALIVE
        ) {
            if (android.provider.Settings.canDrawOverlays(context)) {
                QuickButtonService.resume(context)
            }
        }
    }
}
