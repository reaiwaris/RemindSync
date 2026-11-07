package app.remindsync.remindsync

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Toast
import java.io.File

/**
 * 「不用进应用也能加任务」的入口。
 *
 * Android 10 起剪贴板只有前台应用能读，所以这里从**三个可以读的地方**取证：
 *  1. 输入框内容（TYPE_VIEW_TEXT_CHANGED）—— 默认开；
 *  2. 选中的文字（TYPE_VIEW_TEXT_SELECTION_CHANGED）—— 用户复制的那一段，默认开；
 *  3. 屏幕内容（TYPE_WINDOW_CONTENT_CHANGED / STATE_CHANGED）—— 扫当前窗口文字，
 *     默认关（容易误报，也会更费电）。
 *
 * 三个来源各有开关，存在 SharedPreferences 里，由 Flutter 设置页写入。
 * 识别到「像带时间的任务」就交给 [QuickAddOverlay] 弹一张悬浮卡。
 */
class ClipWatchService : AccessibilityService() {

    private val main = Handler(Looper.getMainLooper())
    private var lastText: String = ""
    private var lastAt: Long = 0L
    private var lastScreenAt: Long = 0L

    // 「复制」这件事没法直接读到剪贴板，所以记住用户最近选中的那段文字：
    // 选择一旦被收起（点「复制」后系统会清掉选区），就把它当作刚复制的内容。
    private var pickedText: String = ""
    private var pickedAt: Long = 0L

    // 拖选择柄会连续发事件：等 350ms 没新事件，再把停下来的选区当成一次复制。
    private var pendingSelection: Runnable? = null

    // Android 10+ 后台应用读不到剪贴板，所以复制内容主要靠无障碍事件取文字；
    // 同一段文字 5 秒内只弹一次卡。
    private val copiedDeduper = ClipTextDeduper()

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onDestroy() {
        instance = null
        super.onDestroy()
    }

    override fun onInterrupt() {}

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val e = event ?: return
        if (!enabled(this)) return

        val type = e.eventType
        // 有些应用在文本变化事件里带上 ACTION_COPY：这是最直接的「刚复制」信号。
        val isCopyAction = type == AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED &&
            e.action == ACTION_COPY
        val fromInput = type == AccessibilityEvent.TYPE_VIEW_FOCUSED ||
            (type == AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED && !isCopyAction)
        val fromCopy = type == AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED ||
            isCopyAction
        val fromScreen = type == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED ||
            type == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED
        if (!fromInput && !fromCopy && !fromScreen) return

        // 三个来源各自一个开关，用户在设置里单独开关。
        if (fromInput && !sourceOn(this, "src_input")) return
        if (fromCopy && !sourceOn(this, "src_copy")) return
        if (fromScreen && !sourceOn(this, "src_screen")) return

        // 自己应用里的界面不弹：那是在编辑任务，不是从别处收一句话。
        if (e.packageName == packageName) return

        val now = System.currentTimeMillis()
        val node: AccessibilityNodeInfo? = e.source

        // 「屏幕内容」：扫当前窗口所有文字，节流 6 秒。
        if (fromScreen) {
            if (now - lastScreenAt < 6000) return
            lastScreenAt = now
            val screen = screenText() ?: return
            if (screen == lastText) return
            val parsed = QuickParse.parse(screen) ?: return
            lastText = screen
            main.post { QuickAddOverlay.show(this, parsed) }
            return
        }

        // 「复制」动作：直接取节点全文/事件文本，不再依赖被系统拒绝的剪贴板。
        if (isCopyAction) {
            val copied = node?.text?.toString()?.trim().orEmpty()
                .ifEmpty { e.text.joinToString(" ").trim() }
            if (copied.length >= 2) handleCopied(copied, now)
            return
        }

        // 「复制内容」：Android 10+ 后台读不到剪贴板，于是从无障碍事件取文字——
        //   · 拖选择柄时记下选中的那段字，停手 350ms 就当作一次复制；
        //   · 选区被收起（点「复制」之后系统可能清空选区）也交出去。
        // 以前要等「选区被收起」才处理，很多应用点「复制」并不收起选区，
        // 于是微信里复制了也永远不弹卡。
        if (fromCopy) {
            val full = node?.text?.toString().orEmpty()
            val start = e.fromIndex
            val end = e.toIndex
            // 有些应用（含部分微信版本）不给 source 节点，但事件里带着选中文字。
            val eventText = e.text.joinToString(" ").trim()
            val selected = if (start >= 0 && end > start && end <= full.length) {
                full.substring(start, end).trim()
            } else {
                eventText
            }

            if (selected.length >= 2) {
                pickedText = selected
                pickedAt = now
                pendingSelection?.let { main.removeCallbacks(it) }
                val runnable = Runnable {
                    pendingSelection = null
                    handleCopied(selected, System.currentTimeMillis())
                }
                pendingSelection = runnable
                main.postDelayed(runnable, 350)
                return
            }

            val picked = pickedText
            pickedText = ""
            if (picked.length >= 2 && now - pickedAt in 1..1500) {
                handleCopied(picked, now)
            }
            // 光标移动（没选中任何字）也会发这个事件：不读剪贴板，避免把上次
            // 复制的东西反复弹出来。Android 10+ 后台本来也读不到剪贴板。
            return
        }

        // 「输入框内容」：有些应用（自绘输入框 / WebView）不上报 isEditable，
        // 类名里带 EditText 也认；取不到节点文字时退回事件自带的文本。
        val looksEditable = node != null &&
            (node.isEditable || node.className?.toString()?.contains("EditText") == true)
        if (node != null && (node.isPassword || node.inputType and 0x00000080 != 0)) return

        var text = node?.text?.toString()?.trim().orEmpty()
        if (text.isEmpty()) text = e.text.joinToString(" ").trim()
        if (!looksEditable && text.isEmpty()) return
        if (text.length < 4 || text.length > 200) return
        if (text == lastText) return
        if (text == RecentTexts.last(this) && !RecentTexts.expired(this)) return
        if (now - lastAt < 4000) return

        val parsed = QuickParse.parse(text) ?: return
        lastText = text
        lastAt = now
        RecentTexts.remember(this, text)
        main.post { QuickAddOverlay.show(this, parsed) }
    }

    /**
     * 复制/选中得到一段文字：拆成候选任务，弹悬浮卡。
     *
     * 同一条文字 5 秒内只弹一次（选择事件 + 复制动作常常同一条文字连发）。
     */
    private fun handleCopied(text: String, now: Long) {
        val normalized = text.trim()
        if (normalized.length < 2 || normalized.length > 1000) return
        if (!copiedDeduper.accept(normalized, now)) return
        val candidates = ClipText.candidates(normalized, now)
        if (candidates.isEmpty()) return
        lastText = normalized
        lastAt = now
        RecentTexts.remember(this, normalized)
        val tasks = candidates.map { QuickTask(it.title, it.at, it.note) }
        main.post { QuickAddOverlay.showCandidates(this, tasks) }
    }

    /** 扫当前窗口里的文字（最多三层，避免在长列表里卡住）。 */
    private fun screenText(): String? {
        val root = rootInActiveWindow ?: return null
        val builder = StringBuilder()
        fun walk(node: AccessibilityNodeInfo?, depth: Int) {
            if (node == null || depth > 3) return
            node.text?.toString()?.let { if (it.isNotBlank()) builder.append(it).append(' ') }
            for (i in 0 until node.childCount) walk(node.getChild(i), depth + 1)
        }
        walk(root, 0)
        val text = builder.toString().trim()
        return if (text.length in 4..300) text else null
    }

    companion object {
        /** AccessibilityNodeInfo.ACTION_COPY：部分应用在文本变化事件里带上「复制」动作。 */
        const val ACTION_COPY = 0x00004000

        /** 当前活着的服务实例。 */
        var instance: ClipWatchService? = null

        /** 用户在设置里关掉这个功能时，这里会返回 false。 */
        fun enabled(context: Context): Boolean {
            val flag = File(context.filesDir, "quick_add_enabled")
            return !flag.exists() || flag.readText().trim() != "0"
        }

        /** 某一类来源是否开启（屏幕内容默认关，其余默认开）。 */
        fun sourceOn(context: Context, key: String): Boolean {
            val prefs = context.getSharedPreferences("remindsync_clip_sources", Context.MODE_PRIVATE)
            return prefs.getBoolean(key, key != "src_screen")
        }

        /** Flutter 设置页改开关时写进来。 */
        fun setSource(context: Context, key: String, on: Boolean) {
            context.getSharedPreferences("remindsync_clip_sources", Context.MODE_PRIVATE)
                .edit().putBoolean(key, on).apply()
        }

        /** 打开系统的无障碍设置页，让用户给本应用授权。 */
        fun openSettings(context: Context) {
            val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(intent)
            } catch (error: Exception) {
                Toast.makeText(context, "打不开无障碍设置：${error.message}", Toast.LENGTH_LONG).show()
            }
        }
    }
}

/** 记住最近处理过的那句文字，避免同一句话反复弹卡。 */
object RecentTexts {
    private const val KEY = "clip_recent_text"
    private const val KEY_AT = "clip_recent_at"

    fun remember(context: Context, text: String) {
        context.getSharedPreferences("remindsync_clip", Context.MODE_PRIVATE)
            .edit().putString(KEY, text).putLong(KEY_AT, System.currentTimeMillis()).apply()
    }

    fun last(context: Context): String =
        context.getSharedPreferences("remindsync_clip", Context.MODE_PRIVATE)
            .getString(KEY, "") ?: ""

    /** 半小时内不再问同一句。 */
    fun expired(context: Context): Boolean {
        val at = context.getSharedPreferences("remindsync_clip", Context.MODE_PRIVATE)
            .getLong(KEY_AT, 0L)
        return System.currentTimeMillis() - at > 30 * 60 * 1000L
    }
}
