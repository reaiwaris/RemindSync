package app.remindsync.remindsync

import android.animation.ValueAnimator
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
import android.view.Choreographer
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.WindowInsets
import android.view.animation.AccelerateInterpolator
import android.view.animation.AccelerateDecelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.view.animation.OvershootInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import java.util.Calendar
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
        private const val REQUEST_RESTART_SOON = 20261222
        private const val COMPLETIONS_FILE = "pending_quick_completions.json"
        private const val PEEK_LEAD_MS = 10 * 60_000L
        private const val PEEK_SHOW_MS = 90_000L

        /** MainActivity 装上：原生完成/添加后让 Flutter 读队列并刷新。 */
        @Volatile
        var dartRefresh: (() -> Unit)? = null

        @Volatile
        var instance: QuickButtonService? = null

        /** 应用（任意 Activity）是否在前台；在前台时悬浮按钮自动收起。 */
        @Volatile
        var appVisible = false

        fun setAppVisible(context: Context, visible: Boolean) {
            appVisible = visible
            if (visible) {
                instance?.hideForApp()
            } else {
                resume(context)
            }
        }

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

        /** 划掉最近任务后几秒再确认一次：进程真被 ROM 收了也能把悬浮服务拉回来。 */
        private fun scheduleRestartSoon(context: Context) {
            val manager = context.getSystemService(AlarmManager::class.java) ?: return
            val intent = Intent(context, QuickButtonBootReceiver::class.java).setAction(ACTION_KEEP_ALIVE)
            val pending = PendingIntent.getBroadcast(
                context,
                REQUEST_RESTART_SOON,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val at = SystemClock.elapsedRealtime() + 3_000L
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms()) {
                        manager.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pending)
                    } else {
                        manager.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pending)
                    }
                } else {
                    manager.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, at, pending)
                }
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
            val restart = PendingIntent.getBroadcast(
                context,
                REQUEST_RESTART_SOON,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            runCatching { manager.cancel(restart) }
        }

        fun stop(context: Context) {
            runCatching { context.stopService(Intent(context, QuickButtonService::class.java)) }
        }
    }

    private lateinit var windowManager: WindowManager
    private var buttonView: View? = null
    private var buttonIcon: ImageView? = null
    private var buttonParams: WindowManager.LayoutParams? = null
    private var popupRoot: FrameLayout? = null
    private var popupSheet: LinearLayout? = null
    private var popupContent: LinearLayout? = null
    private var popupScroll: ScrollView? = null
    private var popupTheme: JSONObject? = null
    private var popupToast: View? = null
    private var popupToastTask: Runnable? = null
    private var popupHeightAnimator: ValueAnimator? = null
    private var popupPlusSize = 0
    private var pendingUndoId: String? = null
    private var pendingUndoPayload: String? = null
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
    private var snapAnimator: ValueAnimator? = null
    private var closeView: View? = null
    private var closeParams: WindowManager.LayoutParams? = null
    private var closeHot = false
    private var dragFramePosted = false
    private var dragTargetX = 0
    private var dragTargetY = 0
    private var sectionOverdue = JSONArray()
    private var sectionFocus = JSONArray()
    private var sectionNext = JSONArray()
    private var peekTaskId: String? = null
    private var flashCardId: String? = null
    private var peekExpanded = false
    private var peekUntil = 0L
    private var peekAnimator: ValueAnimator? = null
    private val peekedIds = mutableSetOf<String>()
    private var buttonPeekView: LinearLayout? = null
    private var buttonPeekTitle: TextView? = null
    private var buttonPeekTime: TextView? = null
    private val main = Handler(Looper.getMainLooper())
    private val dragFrameCallback = object : Choreographer.FrameCallback {
        override fun doFrame(frameTimeNanos: Long) {
            dragFramePosted = false
            val view = buttonView ?: return
            val params = buttonParams ?: return
            if (!dragging) return
            params.x = dragTargetX
            params.y = dragTargetY
            clampDrag(params)
            dragTargetX = params.x
            dragTargetY = params.y
            runCatching { windowManager.updateViewLayout(view, params) }
            updateCloseTarget(params)
        }
    }
    private val ticker = object : Runnable {
        override fun run() {
            if (payload.length() == 0) return
            val before = sectionSignature()
            reclassifySections()
            updateButtonPriorityColor()
            if (popupRoot != null && before != sectionSignature()) refreshPopupContent()
            main.postDelayed(this, 30_000L)
        }
    }
    private val peekTicker = object : Runnable {
        override fun run() {
            updatePeekState()
            main.postDelayed(this, 1_000L)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        ensureChannel()
        startForeground(NOTIFICATION_ID, buildNotification())
        windowManager = getSystemService(WindowManager::class.java)
        payload = readPayload()
        if (payload.length() == 0 || !canOverlay()) {
            stopSelf()
            return
        }
        reclassifySections()
        showButton()
        main.postDelayed(ticker, 30_000L)
        main.postDelayed(peekTicker, 1_000L)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        payload = readPayload()
        if (payload.length() == 0 || !canOverlay()) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (appVisible) {
            hideCloseTarget()
            hidePopup(restoreButton = false, animate = false)
            removeButton()
            return START_STICKY
        }
        reclassifySections()
        updateButtonPriorityColor()
        updatePeekState()
        if (isLandscape()) {
            hideCloseTarget()
            removeButton()
            return START_STICKY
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
        // 划掉最近任务时，按钮仍应该留在屏幕上；几秒后再确认一次，
        // 防止 ROM 顺手把服务进程一起清掉。
        resume(applicationContext)
        scheduleRestartSoon(applicationContext)
        super.onTaskRemoved(rootIntent)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        snapAnimator?.cancel()
        snapAnimator = null
        hideCloseTarget()
        hidePopup(restoreButton = false, animate = false)
        if (isLandscape() || appVisible) {
            // 横屏或应用回到前台时不显示悬浮快捷按钮；竖屏/退到后台后按保存的开关和位置恢复。
            removeButton()
            return
        }
        if (buttonView == null) {
            showButton()
        } else {
            refreshButtonVisual()
        }
        updatePeekState()
    }

    override fun onDestroy() {
        main.removeCallbacks(ticker)
        main.removeCallbacks(peekTicker)
        Choreographer.getInstance().removeFrameCallback(dragFrameCallback)
        main.removeCallbacksAndMessages(null)
        cancelPeekAnimation()
        snapAnimator?.cancel()
        hideCloseTarget()
        snapAnimator = null
        hidePopup(restoreButton = false, animate = false)
        removeButton()
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun readPayload(): JSONObject {
        val raw = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_PAYLOAD, null) ?: return JSONObject()
        return runCatching { JSONObject(raw) }.getOrElse { JSONObject() }
    }

    private fun sortedRows(rows: MutableList<JSONObject>): JSONArray {
        rows.sortBy { it.optLong("dueAt", Long.MAX_VALUE) }
        return JSONArray(rows)
    }

    private fun sectionSignature(): String {
        fun one(rows: JSONArray): String = buildString {
            for (i in 0 until rows.length()) {
                val row = rows.optJSONObject(i) ?: continue
                append(row.optString("id"))
                append(':')
                append(row.optLong("dueAt"))
                append(';')
            }
        }
        return one(sectionOverdue) + '|' + one(sectionNext)
    }

    /** 每次按当前时间重新分：逾期 / 接下来（未来两小时 + 今天剩余）；未来两小时另存一份给按钮配色。 */
    private fun reclassifySections() {
        val now = System.currentTimeMillis()
        val focusEnd = now + 2 * 60 * 60 * 1000L
        val cal = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            add(Calendar.DAY_OF_YEAR, 1)
        }
        val tomorrow = cal.timeInMillis
        val overdue = mutableListOf<JSONObject>()
        val focus = mutableListOf<JSONObject>()
        val remaining = mutableListOf<JSONObject>()
        val items = payload.optJSONArray("items")
        if (items != null) {
            for (i in 0 until items.length()) {
                val row = items.optJSONObject(i) ?: continue
                val due = row.optLong("dueAt", 0L)
                if (due <= 0L) continue
                when {
                    due < now -> overdue.add(row)
                    due <= focusEnd -> focus.add(row)
                    due < tomorrow -> remaining.add(row)
                }
            }
        } else {
            val oldOverdue = payload.optJSONArray("overdue") ?: JSONArray()
            val oldToday = payload.optJSONArray("today") ?: JSONArray()
            for (i in 0 until oldOverdue.length()) oldOverdue.optJSONObject(i)?.let { overdue.add(it) }
            for (i in 0 until oldToday.length()) oldToday.optJSONObject(i)?.let { remaining.add(it) }
        }
        sectionOverdue = sortedRows(overdue)
        sectionFocus = sortedRows(focus)
        val merged = (focus + remaining).toMutableList()
        sectionNext = sortedRows(merged)
    }

    private fun peekTargetWidth(row: JSONObject): Int {
        val screen = resources.displayMetrics.widthPixels
        val maxW = (screen * 2 / 3).coerceAtLeast(buttonWidth(true))
        val scaled = resources.displayMetrics.scaledDensity
        val titlePaint = android.graphics.Paint().apply {
            textSize = 14f * scaled
            typeface = themedTitleTypeface()
        }
        val timePaint = android.graphics.Paint().apply {
            textSize = 12f * scaled
            typeface = Typeface.DEFAULT_BOLD
        }
        val title = row.optString("title")
        val clock = row.optString("clock")
        val desired = dp(24) + titlePaint.measureText(title) + dp(8) + timePaint.measureText(clock)
        return desired.toInt().coerceIn(buttonWidth(true), maxW)
    }

    /**
     * 到期前 10 分钟把便签「伸出来」：标题替代对勾、右侧显示时间，90 秒后自动缩回。
     * 比整块按钮不停闪烁更醒目，也留出足够时间看清内容；设置里可以单独关闭。
     */
    private fun updatePeekState() {
        if (appVisible) return
        if (!payload.optBoolean("peekReminder", true)) {
            if (peekTaskId != null || peekExpanded) {
                peekTaskId = null
                endPeek(animate = false)
            }
            peekedIds.clear()
            return
        }
        val now = System.currentTimeMillis()
        val items = payload.optJSONArray("items") ?: JSONArray()
        val active = mutableListOf<JSONObject>()
        for (i in 0 until items.length()) {
            val row = items.optJSONObject(i) ?: continue
            val id = row.optString("id")
            val due = row.optLong("dueAt", 0L)
            if (id.isEmpty() || due <= now || row.optInt("count", 0) <= 0) continue
            if (now >= due - PEEK_LEAD_MS) active.add(row)
        }
        val activeIds = active.map { it.optString("id") }.toMutableSet()
        peekedIds.retainAll(activeIds)
        val current = peekTaskId
        if (current != null) {
            if (now >= peekUntil || current !in activeIds) {
                peekTaskId = null
                endPeek(animate = current in activeIds)
            }
            return
        }
        if (popupRoot != null || buttonView == null || isLandscape() || dragging) return
        val candidate = active.sortedBy { it.optLong("dueAt", Long.MAX_VALUE) }
            .firstOrNull { it.optString("id") !in peekedIds }
        if (candidate == null) return
        // 同一批同时进入 10 分钟窗口的任务只弹最紧急的一条，避免连续弹多条。
        peekedIds.addAll(activeIds)
        peekTaskId = candidate.optString("id")
        peekUntil = now + PEEK_SHOW_MS
        expandPeek(candidate)
    }

    private fun expandPeek(row: JSONObject) {
        val view = buttonView ?: return
        buttonPeekTitle?.text = row.optString("title")
        buttonPeekTime?.text = row.optString("clock")
        updateButtonIconTint()
        buttonIcon?.visibility = View.GONE
        buttonPeekView?.alpha = 0f
        buttonPeekView?.visibility = View.VISIBLE
        peekExpanded = true
        animatePeekWidth(peekTargetWidth(row), true)
    }

    private fun endPeek(animate: Boolean) {
        if (!peekExpanded) {
            buttonIcon?.visibility = View.VISIBLE
            buttonPeekView?.alpha = 1f
            buttonPeekView?.visibility = View.GONE
            return
        }
        peekExpanded = false
        if (animate) {
            animatePeekWidth(buttonWidth(true), false) {
                buttonIcon?.visibility = View.VISIBLE
                buttonPeekView?.alpha = 1f
                buttonPeekView?.visibility = View.GONE
            }
        } else {
            cancelPeekAnimation()
            buttonIcon?.visibility = View.VISIBLE
            buttonPeekView?.alpha = 1f
            buttonPeekView?.visibility = View.GONE
            val params = buttonParams ?: return
            val metrics = resources.displayMetrics
            params.width = buttonWidth(true)
            params.x = if (edge == "left") 0 else (metrics.widthPixels - params.width).coerceAtLeast(0)
            buttonView?.let { runCatching { windowManager.updateViewLayout(it, params) } }
        }
    }

    private fun animatePeekWidth(targetW: Int, expanding: Boolean, onEnd: (() -> Unit)? = null) {
        val view = buttonView ?: return
        val params = buttonParams ?: return
        peekAnimator?.cancel()
        val startW = params.width
        val startAlpha = buttonPeekView?.alpha ?: 1f
        val endAlpha = if (expanding) 1f else 0f
        val metrics = resources.displayMetrics
        val animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = if (expanding) 320 else 260
            // 先快后慢的展开、干净利落的收拢；同时带内容淡入淡出，不再是硬切。
            interpolator = if (expanding) {
                android.view.animation.PathInterpolator(0.16f, 1f, 0.3f, 1f)
            } else {
                android.view.animation.PathInterpolator(0.4f, 0f, 0.2f, 1f)
            }
            addUpdateListener {
                val f = it.animatedValue as Float
                params.width = (startW + (targetW - startW) * f).toInt()
                params.x = if (edge == "left") 0 else (metrics.widthPixels - params.width).coerceAtLeast(0)
                buttonPeekView?.alpha = startAlpha + (endAlpha - startAlpha) * f
                runCatching { windowManager.updateViewLayout(view, params) }
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    if (peekAnimator === animation) peekAnimator = null
                    onEnd?.invoke()
                }
            })
        }
        peekAnimator = animator
        animator.start()
    }

    private fun cancelPeekAnimation() {
        peekAnimator?.cancel()
        peekAnimator = null
    }

    private fun acknowledgePeekForPopup() {
        val id = peekTaskId ?: return
        if (id.isNotEmpty()) {
            peekedIds.add(id)
            flashCardId = id
        }
        peekTaskId = null
        endPeek(animate = false)
    }

    private fun canOverlay(): Boolean = android.provider.Settings.canDrawOverlays(this)

    private fun isLandscape(): Boolean =
        resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE

    private fun showButton() {
        if (buttonView != null || !canOverlay() || isLandscape() || appVisible) return
        val metrics = resources.displayMetrics
        edge = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_EDGE, "right") ?: "right"
        val view = buildButton()
        // 初始形态就是便签，不能再按拖动时的 52×52 圆球尺寸摆放；
        // 否则横竖屏切换/重新进入后，按钮会比拖动后宽高一截。
        val w = buttonWidth(true)
        val h = buttonHeight(true)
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
            view.setLayerType(View.LAYER_TYPE_HARDWARE, null)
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

    /** 应用内页面回到前台时由 Activity 生命周期调用：收起浮层，退出应用再恢复。 */
    private fun hideForApp() {
        main.post {
            if (!appVisible) return@post
            snapAnimator?.cancel()
            hideCloseTarget()
            hidePopup(restoreButton = false, animate = false)
            removeButton()
        }
    }

    /** 快速添加页收起后由 Activity 调用：把弹窗外沿的悬浮按钮恢复出来。 */
    fun showButtonAfterOverlay() {
        main.post { showButtonAnimated() }
    }

    private fun removeButton() {
        cancelPeekAnimation()
        val view = buttonView ?: return
        runCatching { windowManager.removeViewImmediate(view) }
        buttonView = null
        buttonParams = null
        buttonIcon = null
        buttonPeekView = null
        buttonPeekTitle = null
        buttonPeekTime = null
        peekExpanded = false
        peekTaskId = null
    }

    private fun buttonWidth(note: Boolean): Int = dp(52)
    private fun buttonHeight(note: Boolean): Int = dp(if (note) 40 else 52)

    private fun buildButton(): View {
        return FrameLayout(this).apply {
            val icon = ImageView(this@QuickButtonService).apply {
                setImageResource(R.drawable.ic_quick_check)
                scaleType = ImageView.ScaleType.CENTER_INSIDE
                setPadding(dp(11), dp(7), dp(11), dp(7))
            }
            buttonIcon = icon
            addView(
                icon,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT,
                ),
            )
            val peek = LinearLayout(this@QuickButtonService).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                visibility = View.GONE
                setPadding(dp(12), 0, dp(12), 0)
            }
            val peekTitle = TextView(this@QuickButtonService).apply {
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                setTypeface(themedTitleTypeface(), Typeface.BOLD)
                includeFontPadding = false
            }
            val peekTime = TextView(this@QuickButtonService).apply {
                maxLines = 1
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                setTypeface(Typeface.DEFAULT_BOLD)
                includeFontPadding = false
            }
            peek.addView(
                peekTitle,
                LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginEnd = dp(8)
                },
            )
            peek.addView(
                peekTime,
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ),
            )
            buttonPeekView = peek
            buttonPeekTitle = peekTitle
            buttonPeekTime = peekTime
            addView(
                peek,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT,
                ),
            )
            background = buttonBackground(note = true)
            updateButtonIconTint()
        }
    }

    private fun buttonFillColor(): Int {
        val fallback = Color.parseColor("#242422")
        if (!payload.optBoolean("priorityButton", false)) return fallback
        // 最该关注 = 接下来的两小时；按开始时间升序，第一条就是离现在最近的。
        val row = sectionFocus.optJSONObject(0) ?: return fallback
        val raw = row.optString("priorityColor")
        if (!raw.startsWith("#")) return fallback
        return runCatching { Color.parseColor(raw) }.getOrDefault(fallback)
    }

    private fun buttonIconTint(): Int =
        if (Color.luminance(buttonFillColor()) > 0.62f) Color.BLACK else Color.WHITE

    private fun updateButtonIconTint() {
        val tint = buttonIconTint()
        buttonIcon?.setColorFilter(tint)
        buttonPeekTitle?.setTextColor(tint)
        buttonPeekTime?.setTextColor(tint)
    }

    private fun updateButtonPriorityColor() {
        val view = buttonView ?: return
        view.background = buttonBackground(note = !dragging)
        updateButtonIconTint()
    }

    private fun buttonBackground(note: Boolean): GradientDrawable {
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            if (note) {
                val r = dp(20).toFloat()
                cornerRadii = if (edge == "right") {
                    floatArrayOf(r, r, 0f, 0f, 0f, 0f, r, r)
                } else {
                    floatArrayOf(0f, 0f, r, r, r, r, 0f, 0f)
                }
            } else {
                cornerRadius = dp(26).toFloat()
            }
            setColor(buttonFillColor())
            setStroke(dp(1), Color.parseColor("#3A3A37"))
        }
    }

    private fun hideButtonForPopup() {
        cancelPeekAnimation()
        peekExpanded = false
        buttonIcon?.visibility = View.VISIBLE
        buttonPeekView?.alpha = 1f
        buttonPeekView?.visibility = View.GONE
        val view = buttonView ?: return
        view.animate().cancel()
        view.visibility = View.INVISIBLE
    }

    private fun showButtonAnimated() {
        if (popupRoot != null || isLandscape() || appVisible) return
        val view = buttonView ?: return
        cancelPeekAnimation()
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
            .withEndAction { updatePeekState() }
            .start()
    }

    private fun buttonTouch(): View.OnTouchListener {
        val slop = ViewConfiguration.get(this).scaledTouchSlop
        return View.OnTouchListener { view, event ->
            val params = buttonParams ?: return@OnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    snapAnimator?.cancel()
                    snapAnimator = null
                    downRawX = event.rawX
                    downRawY = event.rawY
                    startX = params.x
                    startY = params.y
                    dragTargetX = params.x
                    dragTargetY = params.y
                    dragging = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downRawX
                    val dy = event.rawY - downRawY
                    if (!dragging && (abs(dx) > slop || abs(dy) > slop)) {
                        dragging = true
                        if (peekTaskId != null || peekExpanded) {
                            cancelPeekAnimation()
                            peekTaskId = null
                            peekExpanded = false
                            buttonIcon?.visibility = View.VISIBLE
                            buttonPeekView?.visibility = View.GONE
                        }
                        val cx = params.x + params.width / 2
                        val cy = params.y + params.height / 2
                        params.width = buttonWidth(false)
                        params.height = buttonHeight(false)
                        params.x = cx - params.width / 2
                        params.y = cy - params.height / 2
                        view.background = buttonBackground(note = false)
                        updateButtonIconTint()
                        showCloseTarget()
                        clampDrag(params)
                        // 形态变化后以当前位置为新的拖动起点，避免手指一动就跳。
                        startX = params.x
                        startY = params.y
                        dragTargetX = params.x
                        dragTargetY = params.y
                        downRawX = event.rawX
                        downRawY = event.rawY
                    }
                    if (dragging) {
                        // 合并到下一帧再移动悬浮窗：手指事件比刷新快时不会一抖一抖。
                        dragTargetX = startX + (event.rawX - downRawX).toInt()
                        dragTargetY = startY + (event.rawY - downRawY).toInt()
                        if (!dragFramePosted) {
                            dragFramePosted = true
                            Choreographer.getInstance().postFrameCallback(dragFrameCallback)
                        }
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (dragging) {
                        dragging = false
                        if (dragFramePosted) {
                            dragFramePosted = false
                            Choreographer.getInstance().removeFrameCallback(dragFrameCallback)
                            params.x = dragTargetX
                            params.y = dragTargetY
                            clampDrag(params)
                            runCatching { windowManager.updateViewLayout(view, params) }
                        }
                        val close = event.actionMasked == MotionEvent.ACTION_UP && inCloseZone(params)
                        hideCloseTarget()
                        if (close) {
                            closeFromDropZone()
                        } else {
                            snapToEdge(params)
                        }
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

    private fun inCloseZone(params: WindowManager.LayoutParams): Boolean {
        val h = resources.displayMetrics.heightPixels
        return params.y + params.height / 2 >= h * 7 / 8
    }

    /** 拖动时在底部 1/8 显示关闭按钮；松手在里面就把悬浮按钮收起。 */
    private fun showCloseTarget() {
        if (closeView != null || isLandscape()) return
        val metrics = resources.displayMetrics
        val size = dp(58)
        val view = ImageView(this).apply {
            setImageResource(R.drawable.ic_qa_close)
            setColorFilter(Color.WHITE)
            setPadding(dp(16), dp(16), dp(16), dp(16))
            scaleType = ImageView.ScaleType.FIT_CENTER
            background = closeTargetBackground(false)
            alpha = 0.62f
        }
        val params = WindowManager.LayoutParams(
            size,
            size,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (metrics.widthPixels - size) / 2
            y = (metrics.heightPixels - size - dp(28)).coerceAtLeast(0)
        }
        runCatching {
            windowManager.addView(view, params)
            closeView = view
            closeParams = params
            closeHot = false
        }
    }

    private fun closeTargetBackground(hot: Boolean): GradientDrawable {
        return GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(if (hot) 0xFFE5484D.toInt() else 0xFF212121.toInt())
        }
    }

    private fun updateCloseTarget(params: WindowManager.LayoutParams) {
        val view = closeView ?: return
        val hot = inCloseZone(params)
        if (hot == closeHot) return
        closeHot = hot
        view.background = closeTargetBackground(hot)
        view.alpha = if (hot) 1f else 0.62f
        // 不再放大到窗口外；窗口大小就是红圈边界，放大时边缘会被裁掉。
        view.animate().cancel()
        view.scaleX = 1f
        view.scaleY = 1f
    }

    private fun hideCloseTarget() {
        val view = closeView
        closeView = null
        closeParams = null
        closeHot = false
        if (view != null) runCatching { windowManager.removeViewImmediate(view) }
    }

    /**
     * 拖进底部 1/8 松手：此刻只隐藏，不改开关、不清 payload。
     * 重新进入应用时 QuickButtonBridge 会按保存的开关再把它拉起来。
     */
    private fun closeFromDropZone() {
        cancelKeepAlive(applicationContext)
        removeButton()
        stopSelf()
    }

    private fun clampDrag(params: WindowManager.LayoutParams) {
        val metrics = resources.displayMetrics
        params.x = params.x.coerceIn(0, (metrics.widthPixels - params.width).coerceAtLeast(0))
        // 拖动时允许进入底部 1/8：那里是拖放关闭区，松手前由 close zone 判定。
        params.y = params.y.coerceIn(0, (metrics.heightPixels - params.height).coerceAtLeast(0))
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
        val targetW = buttonWidth(true)
        val targetH = buttonHeight(true)
        val targetX = if (edge == "left") 0 else (metrics.widthPixels - targetW).coerceAtLeast(0)
        val centerY = params.y + params.height / 2
        val targetY = (centerY - targetH / 2).coerceIn(0, maxY(targetH))
        val view = buttonView
        if (view == null) {
            params.width = targetW
            params.height = targetH
            params.x = targetX
            params.y = targetY
            savePosition(params)
            return
        }
        snapAnimator?.cancel()
        val startX = params.x
        val startY = params.y
        val startW = params.width
        val startH = params.height
        view.background = buttonBackground(note = true)
        updateButtonIconTint()
        val animator = ValueAnimator.ofFloat(0f, 1f)
        animator.duration = 240
        animator.interpolator = DecelerateInterpolator()
        animator.addUpdateListener {
            val f = it.animatedValue as Float
            params.width = (startW + (targetW - startW) * f).toInt()
            params.height = (startH + (targetH - startH) * f).toInt()
            params.x = (startX + (targetX - startX) * f).toInt()
            params.y = (startY + (targetY - startY) * f).toInt()
            runCatching { windowManager.updateViewLayout(view, params) }
        }
        animator.addListener(object : android.animation.AnimatorListenerAdapter() {
            override fun onAnimationEnd(animation: android.animation.Animator) {
                params.width = targetW
                params.height = targetH
                params.x = targetX
                params.y = targetY
                runCatching { windowManager.updateViewLayout(view, params) }
                savePosition(params)
                if (snapAnimator === animation) snapAnimator = null
            }
        })
        snapAnimator = animator
        animator.start()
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
        if (peekExpanded) {
            view.background = buttonBackground(note = true)
            updateButtonIconTint()
            return
        }
        if (!dragging) {
            cancelPeekAnimation()
            peekExpanded = false
            buttonIcon?.visibility = View.VISIBLE
            buttonPeekView?.visibility = View.GONE
            params.width = buttonWidth(true)
            params.height = buttonHeight(true)
            params.x = if (edge == "left") 0
            else (resources.displayMetrics.widthPixels - params.width).coerceAtLeast(0)
            params.y = params.y.coerceIn(0, maxY(params.height))
            view.background = buttonBackground(note = true)
            updateButtonIconTint()
            runCatching { windowManager.updateViewLayout(view, params) }
        }
    }

    private fun togglePopup() {
        if (popupRoot != null) hidePopup() else showPopup()
    }

    private fun statusTopInset(): Int = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        val wm = getSystemService(WindowManager::class.java)
        wm.currentWindowMetrics.windowInsets
            .getInsets(WindowInsets.Type.statusBars() or WindowInsets.Type.displayCutout())
            .top
    } else {
        val id = resources.getIdentifier("status_bar_height", "dimen", "android")
        if (id > 0) resources.getDimensionPixelSize(id) else dp(24)
    }

    private fun sheetHeightMax(): Int {
        val h = resources.displayMetrics.heightPixels
        return (h - statusTopInset() - dp(8)).coerceAtLeast(h / 2)
    }

    private fun themedTitleTypeface(): Typeface {
        val theme = popupTheme ?: payload.optJSONObject("theme")
        return when {
            theme?.optBoolean("pixel", false) == true -> Typeface.MONOSPACE
            theme?.optBoolean("serif", false) == true -> Typeface.SERIF
            else -> Typeface.DEFAULT
        }
    }

    private fun themeColor(key: String, fallback: Int): Int {
        val raw = popupTheme?.optString(key).orEmpty()
        if (raw.isEmpty()) return fallback
        return runCatching { Color.parseColor(raw) }.getOrDefault(fallback)
    }

    private fun showPopup() {
        if (popupRoot != null || popupClosing || buttonView == null) return
        popupDark = payload.optBoolean("dark", true)
        popupTheme = payload.optJSONObject("theme")
        val dark = popupDark
        val metrics = resources.displayMetrics
        popupMinHeight = metrics.heightPixels / 2
        popupMaxHeight = sheetHeightMax()
        popupHeight = popupMinHeight
        acknowledgePeekForPopup()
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
            setOnClickListener { hidePopup() }
        }

        val glass = popupTheme?.optBoolean("glassEnabled", false) == true
        val sheetColor = if (glass) {
            themeColor("sheetCard", if (dark) 0xFF1E1E22.toInt() else 0xFFFFFFFF.toInt())
        } else {
            themeColor("sheet", if (dark) 0xFF141417.toInt() else 0xFFEDEDED.toInt())
        }
        val sheet = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = popupSheetBackground(
                sheetColor,
                dp((popupTheme?.optDouble("sheetRadius", 16.0) ?: 16.0).roundToInt())
                    .coerceAtLeast(dp(4)),
            )
            elevation = dp(12).toFloat()
            isClickable = true
            setOnClickListener { }
        }

        val handleHost = FrameLayout(this).apply {
            minimumHeight = dp(32)
            setOnTouchListener(sheetDrag())
        }
        val pill = View(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(2).toFloat()
                setColor(themeColor("inkTertiary", if (dark) 0xFF6E6E6E.toInt() else 0xFFB0B0B0.toInt()))
            }
        }
        handleHost.addView(pill, FrameLayout.LayoutParams(dp(36), dp(4), Gravity.CENTER))
        sheet.addView(
            handleHost,
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(32)),
        )

        val contentHost = FrameLayout(this)
        val scroll = ScrollView(this).apply {
            isVerticalScrollBarEnabled = false
            isHorizontalScrollBarEnabled = false
            isFillViewport = false
            clipToPadding = false
            setPadding(dp(18), 0, dp(18), dp(88))
            isFocusable = false
        }
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }
        popupContent = content
        reclassifySections()
        populatePopupContent(content)
        scroll.addView(
            content,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        popupScroll = scroll
        contentHost.addView(
            scroll,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ),
        )

        val floatingPlus = popupTheme?.optBoolean("floatingTabBar", false) == true
        val plusSize = if (floatingPlus) {
            dp((popupTheme?.optDouble("floatingBarHeight", 56.0) ?: 56.0).roundToInt())
        } else {
            dp(52)
        }
        val plusIconSize = if (floatingPlus) {
            dp((popupTheme?.optDouble("floatingBarIcon", 26.0) ?: 26.0).roundToInt())
        } else {
            dp(28)
        }
        val plusPadding = ((plusSize - plusIconSize) / 2).coerceAtLeast(dp(4))
        val plusColor = if (floatingPlus) {
            themeColor("ink", if (dark) 0xFFF2F2F2.toInt() else 0xFF0A0A0A.toInt())
        } else {
            themeColor("onInk", if (dark) 0xFF0A0A0A.toInt() else 0xFFF7F7F5.toInt())
        }
        val plusBg = if (floatingPlus) {
            val base = themeColor("barGlass", if (dark) 0xFF1E1E22.toInt() else 0xFFFFFFFF.toInt())
            // App's floating bar GlassSurface keeps at least 72% opacity for frost.
            val alpha = Color.alpha(base)
            val frosted = if (alpha >= 255) 184 else maxOf(alpha, 184)
            Color.argb(frosted, Color.red(base), Color.green(base), Color.blue(base))
        } else {
            themeColor("ink", if (dark) 0xFFF2F2F2.toInt() else 0xFF0A0A0A.toInt())
        }
        val plus = ImageView(this).apply {
            setImageResource(R.drawable.ic_qa_add)
            setColorFilter(plusColor)
            background = GradientDrawable().apply {
                shape = if (floatingPlus) GradientDrawable.RECTANGLE else GradientDrawable.OVAL
                if (floatingPlus) {
                    cornerRadius = dp(
                        (popupTheme?.optDouble("floatingBarRadius", 24.0) ?: 24.0).roundToInt()
                    ).toFloat()
                    setStroke(
                        dp(1),
                        themeColor(
                            "floatingBarBorder",
                            if (dark) 0xFF2A2A2E.toInt() else 0xFFEDEDEA.toInt(),
                        ),
                    )
                }
                setColor(plusBg)
            }
            setPadding(plusPadding, plusPadding, plusPadding, plusPadding)
            scaleType = ImageView.ScaleType.FIT_CENTER
            contentDescription = "添加任务"
            setOnClickListener { openAddOverlay() }
        }
        popupPlusSize = plusSize
        contentHost.addView(
            plus,
            FrameLayout.LayoutParams(plusSize, plusSize, Gravity.BOTTOM or Gravity.END).apply {
                marginEnd = dp(16)
                bottomMargin = dp(16)
            },
        )
        sheet.addView(
            contentHost,
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f),
        )

        popupHeight = desiredPopupHeight()
        val sheetParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            popupHeight,
            Gravity.BOTTOM,
        )
        root.addView(sheet, sheetParams)
        popupRoot = root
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
        }.onFailure {
            popupRoot = null
            popupSheet = null
            popupContent = null
            popupScroll = null
            showButtonAnimated()
        }
    }

    private fun hidePopup(restoreButton: Boolean = true, animate: Boolean = true) {
        val root = popupRoot ?: return
        val sheet = popupSheet
        popupRoot = null
        popupSheet = null
        popupContent = null
        popupScroll = null
        popupHeightAnimator?.cancel()
        popupHeightAnimator = null
        popupToastTask?.let { main.removeCallbacks(it) }
        popupToastTask = null
        // 提示条还开着就关弹窗：这一条完成不再撤回（撤回只活在那 2.5 秒里）。
        finalizePendingUndo()
        dismissPopupToast()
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
    }

    private fun refreshPopupContent() {
        if (popupRoot == null || popupClosing) return
        val content = popupContent ?: return
        reclassifySections()
        populatePopupContent(content)
        updatePopupHeight(true)
    }

    private fun updatePopupHeight(animate: Boolean) {
        val sheet = popupSheet ?: return
        val target = desiredPopupHeight()
        if (target == popupHeight && (sheet.layoutParams?.height ?: 0) == target) return
        popupHeight = target
        val lp = (sheet.layoutParams as? FrameLayout.LayoutParams) ?: return
        if (!animate) {
            lp.height = target
            sheet.layoutParams = lp
            return
        }
        popupHeightAnimator?.cancel()
        val current = sheet.height.coerceAtLeast(lp.height.coerceAtLeast(minOf(popupMinHeight, target)))
        val animator = ValueAnimator.ofInt(current, target)
        animator.duration = 220
        animator.interpolator = DecelerateInterpolator()
        animator.addUpdateListener {
            val value = it.animatedValue as Int
            lp.height = value
            sheet.layoutParams = lp
        }
        animator.addListener(object : android.animation.AnimatorListenerAdapter() {
            override fun onAnimationEnd(animation: android.animation.Animator) {
                lp.height = target
                sheet.layoutParams = lp
            }
        })
        popupHeightAnimator = animator
        animator.start()
    }

    private fun desiredPopupHeight(): Int {
        val content = popupContent ?: return popupMinHeight
        val width = (resources.displayMetrics.widthPixels - dp(36)).coerceAtLeast(1)
        content.measure(
            View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
        )
        val desired = dp(32) + content.measuredHeight + dp(88)
        return desired.coerceIn(popupMinHeight, popupMaxHeight)
    }

    private fun populatePopupContent(parent: LinearLayout) {
        parent.removeAllViews()
        val dark = popupDark
        val ink = themeColor("ink", if (dark) 0xFFF2F2F2.toInt() else 0xFF0A0A0A.toInt())
        val inkMeta = themeColor("inkMeta", if (dark) 0xFF8E8E93.toInt() else 0xFF9A9A94.toInt())
        val inkTertiary =
            themeColor("inkTertiary", if (dark) 0xFF6E6E6E.toInt() else 0xFFB0B0B0.toInt())
        val overdueMark = themeColor("overdueMark", 0xFFF0A020.toInt())
        val chipFill = themeColor("chipFill", if (dark) 0xFF32323A.toInt() else 0xFFEDEDED.toInt())
        val strings = payload.optJSONObject("strings") ?: JSONObject()
        if (sectionOverdue.length() == 0 && sectionNext.length() == 0) {
            addEmptySection(
                parent,
                strings.optString("allEmpty", "今天没有安排"),
                inkTertiary,
                ink,
                iconSize = 48,
                textSize = 16f,
                minHeight = (popupMinHeight - dp(120)).coerceAtLeast(dp(180)),
            )
            flashCardId = null
            return
        }
        val flashId = flashCardId
        flashCardId = null
        if (sectionOverdue.length() > 0) {
            addSectionLabel(
                parent,
                strings.optString("overdue", "逾期"),
                overdueMark,
                sectionOverdue.length(),
                inkMeta,
                chipFill,
            )
            for (i in 0 until sectionOverdue.length()) {
                val row = sectionOverdue.optJSONObject(i) ?: continue
                parent.addView(
                    taskCard(
                        row,
                        overdue = true,
                        ink = ink,
                        inkMeta = inkMeta,
                        overdueMark = overdueMark,
                        flash = flashId != null && row.optString("id") == flashId,
                    ),
                )
            }
        }
        if (sectionNext.length() > 0) {
            addSectionLabel(
                parent,
                strings.optString("next", "接下来"),
                ink,
                sectionNext.length(),
                inkMeta,
                chipFill,
            )
            for (i in 0 until sectionNext.length()) {
                val row = sectionNext.optJSONObject(i) ?: continue
                parent.addView(
                    taskCard(
                        row,
                        overdue = false,
                        ink = ink,
                        inkMeta = inkMeta,
                        overdueMark = overdueMark,
                        flash = flashId != null && row.optString("id") == flashId,
                    ),
                )
            }
        }
    }

    private fun addEmptySection(
        parent: LinearLayout,
        text: String,
        iconColor: Int,
        textColor: Int,
        iconSize: Int = 34,
        textSize: Float = 13f,
        minHeight: Int = 0,
    ) {
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            if (minHeight > 0) minimumHeight = minHeight
            setPadding(0, dp(24), 0, dp(20))
        }
        box.addView(
            ImageView(this).apply {
                setImageResource(R.drawable.ic_qa_empty)
                setColorFilter(iconColor)
                scaleType = ImageView.ScaleType.FIT_CENTER
            },
            LinearLayout.LayoutParams(dp(iconSize), dp(iconSize)),
        )
        box.addView(
            TextView(this).apply {
                this.text = text
                setTextSize(TypedValue.COMPLEX_UNIT_SP, textSize)
                setTextColor(textColor)
                setTypeface(typeface, Typeface.BOLD)
                includeFontPadding = false
            },
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { topMargin = dp(10) },
        )
        parent.addView(
            box,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
    }

    private fun addSectionLabel(
        parent: LinearLayout,
        text: String,
        color: Int,
        count: Int,
        countColor: Int,
        chipColor: Int,
    ) {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(4), 0, dp(4), 0)
        }
        val label = TextView(this).apply {
            this.text = text
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            setTextColor(color)
            setTypeface(themedTitleTypeface(), Typeface.BOLD)
            includeFontPadding = false
        }
        row.addView(
            label,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        val pill = TextView(this).apply {
            this.text = count.toString()
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            setTextColor(countColor)
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
            includeFontPadding = false
            minWidth = dp(20)
            setPadding(dp(6), dp(2), dp(6), dp(2))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(20).toFloat()
                setColor(chipColor)
            }
        }
        row.addView(
            pill,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { marginStart = dp(8) },
        )
        parent.addView(
            row,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(8)
                bottomMargin = dp(8)
            },
        )
    }

    private fun metaIcon(res: Int, tint: Int, size: Int): ImageView {
        return ImageView(this).apply {
            setImageResource(res)
            setColorFilter(tint)
            layoutParams = LinearLayout.LayoutParams(size, size)
        }
    }

    private fun taskCard(
        row: JSONObject,
        overdue: Boolean,
        ink: Int,
        inkMeta: Int,
        overdueMark: Int,
        flash: Boolean = false,
    ): View {
        val radius = dp((popupTheme?.optDouble("radius", 16.0) ?: 16.0).roundToInt()).toFloat()
        val surface = themeColor("surface", if (popupDark) 0xFF17171A.toInt() else 0xFFF7F7F5.toInt())
        val border = themeColor("surfaceBorder", if (popupDark) 0xFF2A2A2E.toInt() else 0xFFEDEDEA.toInt())
        val showBorder = popupTheme?.optBoolean("showBorder", true) ?: true
        val borderWidth = (popupTheme?.optDouble("borderWidth", 1.0) ?: 1.0).toFloat()

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = radius
                setColor(surface)
                if (showBorder) setStroke(dp(borderWidth.coerceAtLeast(0.5f).toInt().coerceAtLeast(1)), border)
            }
        }
        val bar = View(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(5).toFloat()
                setColor(priorityColor(row.optString("priorityColor")))
            }
        }
        card.addView(
            bar,
            LinearLayout.LayoutParams(dp(9), dp(42)).apply {
                leftMargin = dp(7)
                topMargin = dp(10)
                bottomMargin = dp(10)
            },
        )

        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(10), dp(10), dp(14), dp(10))
        }
        card.addView(
            body,
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )

        val titleSize = (popupTheme?.optDouble("titleSize", 17.0) ?: 17.0).toFloat()
        body.addView(
            TextView(this).apply {
                text = row.optString("title")
                setTextSize(TypedValue.COMPLEX_UNIT_SP, titleSize)
                setTextColor(ink)
                setTypeface(themedTitleTypeface(), Typeface.BOLD)
                maxLines = 2
                ellipsize = android.text.TextUtils.TruncateAt.END
                includeFontPadding = false
                setLineSpacing(0f, 1.2f)
            },
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        val meta = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(3), 0, 0)
        }
        val isOverdue = overdue || row.optBoolean("overdue")
        val metaSize = (popupTheme?.optDouble("metaSize", 13.0) ?: 13.0).toFloat()
        val metaColor = if (isOverdue) overdueMark else inkMeta
        fun addTextPiece(value: String) {
            meta.addView(
                TextView(this).apply {
                    text = value
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, metaSize)
                    setTextColor(metaColor)
                    includeFontPadding = false
                },
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { marginStart = dp(5) },
            )
        }
        fun addIcon(res: Int, tint: Int) {
            meta.addView(
                metaIcon(res, tint, dp(14)),
                LinearLayout.LayoutParams(dp(14), dp(14)).apply { marginStart = dp(5) },
            )
        }
        if (isOverdue) {
            addIcon(R.drawable.ic_qa_warning, overdueMark)
            addTextPiece(payload.optJSONObject("strings")?.optString("overdue", "逾期") ?: "逾期")
        }
        addTextPiece(row.optString("clock"))
        if (row.optInt("count", 0) > 0) {
            val strongColor =
                themeColor("priorityHigh", 0xFFE5484D.toInt())
            addIcon(R.drawable.ic_qa_bell, if (row.optBoolean("strong", false)) strongColor else inkMeta)
        }
        if (row.optInt("tags", 0) > 0) {
            addIcon(R.drawable.ic_qa_tag, inkMeta)
            addTextPiece(row.optInt("tags", 0).toString())
        }
        body.addView(
            meta,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )

        card.post {
            val lp = bar.layoutParams as? LinearLayout.LayoutParams ?: return@post
            lp.height = (card.height - dp(20)).coerceAtLeast(dp(8))
            bar.layoutParams = lp
        }

        val id = row.optString("id")
        val checkColor = themeColor("priorityLow", 0xFF6B9BE5.toInt())
        val swipe = SwipeCompleteLayout(id, row.optString("title"), checkColor) { completedId, title ->
            completeFromPopup(completedId, title)
        }
        swipe.setCard(card)
        if (flash) {
            flashCard(card)
            swipe.post {
                val y = swipe.top - dp(8)
                popupScroll?.smoothScrollTo(0, y.coerceAtLeast(0))
            }
        }
        return swipe.also {
            it.layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply { bottomMargin = dp(8) }
        }
    }

    private fun flashCard(card: View) {
        card.post {
            val pulse = ValueAnimator.ofFloat(1f, 0.3f, 1f, 0.3f, 1f, 0.3f, 1f)
            pulse.duration = 1800
            pulse.interpolator = AccelerateDecelerateInterpolator()
            pulse.addUpdateListener { card.alpha = it.animatedValue as Float }
            pulse.start()
        }
    }

    private fun completeFromPopup(id: String, title: String) {
        if (id.isEmpty()) return
        // 上一条完成的撤回窗口先结算；再开这一条。
        finalizePendingUndo()
        pendingUndoPayload = payload.toString()
        pendingUndoId = id
        removeFromPayload(id)
        reclassifySections()
        updateButtonPriorityColor()
        updatePeekState()
        val template = payload.optJSONObject("strings")?.optString("done", "{title} 已标记完成")
            ?: "{title} 已标记完成"
        showPopupToast(template.replace("{title}", title)) { undoPendingCompletion() }
        refreshPopupContent()
    }

    private fun finalizePendingUndo() {
        val id = pendingUndoId ?: return
        pendingUndoId = null
        pendingUndoPayload = null
        enqueueCompletion(this, id)
        requestDartRefresh()
    }

    private fun undoPendingCompletion() {
        val snapshot = pendingUndoPayload
        pendingUndoId = null
        pendingUndoPayload = null
        popupToastTask?.let { main.removeCallbacks(it) }
        popupToastTask = null
        dismissPopupToast()
        if (snapshot != null) {
            payload = runCatching { JSONObject(snapshot) }.getOrElse { payload }
            getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString(KEY_PAYLOAD, payload.toString())
                .apply()
            reclassifySections()
            updateButtonPriorityColor()
            updatePeekState()
            refreshPopupContent()
        }
    }

    private fun removeFromPayload(id: String) {
        for (key in arrayOf("items", "today", "overdue")) {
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

    private fun dismissPopupToast() {
        popupToast?.let { old -> runCatching { popupRoot?.removeView(old) } }
        popupToast = null
    }

    /** 应用内是底部 SnackBar：灰黑底、白字、右侧「撤回」。这里放在加号上方，点整条也能撤回。 */
    private fun showPopupToast(message: String, onUndo: () -> Unit) {
        val root = popupRoot ?: return
        popupToastTask?.let { main.removeCallbacks(it) }
        dismissPopupToast()
        val radius = dp((popupTheme?.optDouble("radius", 16.0) ?: 16.0).roundToInt()).toFloat()
        val actionLabel = payload.optJSONObject("strings")?.optString("undo", "撤回") ?: "撤回"
        val toast = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16), dp(14), dp(16), dp(14))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = radius
                setColor(0xFF212121.toInt())
            }
            elevation = 0f
            isClickable = true
            setOnClickListener { onUndo() }
        }
        toast.addView(
            TextView(this).apply {
                text = message
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
                setTextColor(Color.WHITE)
                setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL))
                maxLines = 2
                ellipsize = android.text.TextUtils.TruncateAt.END
                includeFontPadding = false
            },
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )
        val action = TextView(this).apply {
            text = actionLabel
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTextColor(Color.parseColor("#BB86FC"))
            setTypeface(Typeface.create("sans-serif", Typeface.BOLD))
            setPadding(dp(12), dp(4), 0, dp(4))
            includeFontPadding = false
            isClickable = true
            setOnClickListener { onUndo() }
        }
        toast.addView(
            action,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        root.addView(
            toast,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            ).apply {
                leftMargin = dp(16)
                rightMargin = dp(16)
                bottomMargin = dp(16) + popupPlusSize + dp(12)
            },
        )
        popupToast = toast
        toast.alpha = 0f
        toast.translationY = dp(16).toFloat()
        toast.animate().alpha(1f).translationY(0f).setDuration(180).start()
        val task = Runnable {
            finalizePendingUndo()
            dismissPopupToast()
        }
        popupToastTask = task
        main.postDelayed(task, 2500)
    }

    private fun openAddOverlay() {
        hidePopup(restoreButton = false)
        val intent = Intent(this, QuickAddActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        runCatching { startActivity(intent) }.onFailure {
            showButtonAnimated()
        }
    }

    private fun popupSheetBackground(color: Int, radius: Int): GradientDrawable {
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadii = floatArrayOf(
                radius.toFloat(), radius.toFloat(),
                radius.toFloat(), radius.toFloat(),
                0f, 0f,
                0f, 0f,
            )
            setColor(color)
        }
    }

    /** 顶部把手只负责往下拖关；弹窗高度由内容决定（最小半屏，最大到安全区）。 */
    private fun sheetDrag(): View.OnTouchListener {
        val slop = ViewConfiguration.get(this).scaledTouchSlop
        var startY = 0f
        var moved = false
        return View.OnTouchListener { _, event ->
            val sheet = popupSheet ?: return@OnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    startY = event.rawY
                    moved = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dy = (event.rawY - startY).coerceAtLeast(0f)
                    if (dy > slop) moved = true
                    sheet.translationY = if (dy > 0f) dy else 0f
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (moved && sheet.translationY > dp(64)) {
                        hidePopup()
                    } else {
                        sheet.animate()
                            .translationY(0f)
                            .setDuration(200)
                            .setInterpolator(OvershootInterpolator(0.8f))
                            .start()
                    }
                    true
                }
                else -> false
            }
        }
    }

    /** 任务卡向右滑动完成：后面露出与应用一致的完成圆钮，滑够 60% 才提交。 */
    private inner class SwipeCompleteLayout(
        private val taskId: String,
        private val taskTitle: String,
        private val checkColor: Int,
        private val onCompleted: (String, String) -> Unit,
    ) : FrameLayout(this@QuickButtonService) {
        private var downX = 0f
        private var downY = 0f
        private val slop = ViewConfiguration.get(context).scaledTouchSlop
        private var swiping = false
        private val content = FrameLayout(context)
        private val markHost = FrameLayout(context)
        private var committing = false

        init {
            markHost.setPadding(dp(22), 0, 0, 0)
            val circle = FrameLayout(context).apply {
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(checkColor)
                }
                addView(
                    ImageView(context).apply {
                        setImageResource(R.drawable.ic_qa_check)
                        setColorFilter(Color.WHITE)
                        setPadding(dp(6), dp(6), dp(6), dp(6))
                        scaleType = ImageView.ScaleType.FIT_CENTER
                    },
                    FrameLayout.LayoutParams(
                        FrameLayout.LayoutParams.MATCH_PARENT,
                        FrameLayout.LayoutParams.MATCH_PARENT,
                    ),
                )
            }
            markHost.addView(
                circle,
                FrameLayout.LayoutParams(dp(34), dp(34), Gravity.START or Gravity.CENTER_VERTICAL),
            )
            markHost.alpha = 0f
            addView(
                markHost,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.MATCH_PARENT,
                ),
            )
            addView(
                content,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                ),
            )
        }

        fun setCard(card: View) {
            content.addView(
                card,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                ),
            )
        }

        private fun pull(): Float =
            (content.translationX / (width.coerceAtLeast(1) * 0.60f)).coerceIn(0f, 1f)

        private fun updateMark() {
            val value = pull()
            markHost.visibility = if (content.translationX > dp(4)) View.VISIBLE else View.INVISIBLE
            markHost.alpha = if (content.translationX > dp(2)) 0.35f + 0.65f * value else 0f
        }

        override fun onInterceptTouchEvent(event: MotionEvent): Boolean {
            if (committing) return false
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
            if (committing) return true
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> return true
                MotionEvent.ACTION_MOVE -> {
                    val raw = (event.rawX - downX).coerceAtLeast(0f)
                    val limit = width.coerceAtLeast(1) * 0.92f
                    val dx = if (raw > limit) limit + (raw - limit) * 0.25f else raw
                    content.translationX = dx
                    updateMark()
                    return true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (event.actionMasked == MotionEvent.ACTION_UP &&
                        content.translationX >= width * 0.60f
                    ) {
                        commit()
                    } else {
                        content.animate()
                            .translationX(0f)
                            .setDuration(260)
                            .setInterpolator(OvershootInterpolator(0.75f))
                            .start()
                        markHost.animate().alpha(0f).setDuration(160).start()
                    }
                    return true
                }
            }
            return super.onTouchEvent(event)
        }

        private fun commit() {
            if (committing) return
            committing = true
            performHapticFeedback(HapticFeedbackConstants.CONFIRM)
            markHost.alpha = 1f
            markHost.scaleX = 1f
            markHost.scaleY = 1f
            content.animate()
                .translationX(width * 0.55f)
                .alpha(0f)
                .setDuration(220)
                .setInterpolator(android.view.animation.PathInterpolator(0.3f, 0f, 0.2f, 1f))
                .withEndAction {
                    val lp = layoutParams as? LinearLayout.LayoutParams
                        ?: return@withEndAction
                    val startHeight = height
                    val startMargin = lp.bottomMargin
                    lp.height = startHeight
                    layoutParams = lp
                    val animator = ValueAnimator.ofFloat(1f, 0f)
                    animator.duration = 180
                    animator.addUpdateListener {
                        val factor = it.animatedValue as Float
                        lp.height = (startHeight * factor).toInt().coerceAtLeast(0)
                        lp.bottomMargin = (startMargin * factor).toInt().coerceAtLeast(0)
                        layoutParams = lp
                    }
                    animator.addListener(object : android.animation.AnimatorListenerAdapter() {
                        override fun onAnimationEnd(animation: android.animation.Animator) {
                            (parent as? ViewGroup)?.removeView(this@SwipeCompleteLayout)
                            onCompleted(taskId, taskTitle)
                        }
                    })
                    animator.start()
                }
                .start()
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
