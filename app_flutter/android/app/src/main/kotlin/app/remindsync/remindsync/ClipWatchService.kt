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
        val fromInput = type == AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED ||
            type == AccessibilityEvent.TYPE_VIEW_FOCUSED
        val fromCopy = type == AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED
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

        val node: AccessibilityNodeInfo? = e.source

        // 「复制内容」：Android 10+ 读不到剪贴板，于是跟踪选区——
        //   · 拖选择柄时记下选中的那段字；
        //   · 选区被收起（点「复制」之后系统会清空选区）就算一次复制。
        if (fromCopy) {
            val full = node?.text?.toString().orEmpty()
            val start = e.fromIndex
            val end = e.toIndex
            val selected = if (start >= 0 && end > start && end <= full.length) {
                full.substring(start, end).trim()
            } else {
                ""
            }

            if (selected.length >= 4) {
                // 还在选：先记下来，等它被收起。
                pickedText = selected
                pickedAt = now
                return
            }

            // 选区收起了：如果刚刚选过东西，视作复制。
            var copied = pickedText
            val fresh = now - pickedAt in 1..20000
            pickedText = ""
            // 选区没记到（有些应用不发选择事件）：再试一次剪贴板。
            // Android 10+ 常被系统拒绝，所以只是「能读到就用」的兜底。
            if (copied.length < 4 && !fresh) {
                copied = clipboardText().orEmpty()
            }
            if (copied.length < 4) return
            if (copied == lastText) return
            if (now - lastAt < 2000) return
            val parsed = QuickParse.parse(copied) ?: return
            lastText = copied
            lastAt = now
            RecentTexts.remember(this, copied)
            main.post { QuickAddOverlay.show(this, parsed) }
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

    /** 扫当前窗口里的文字（最多三层，避免在长列表里卡住）。 */
    /** 读剪贴板（可能被系统拒绝，读不到就返回 null）。 */
    private fun clipboardText(): String? {
        return try {
            val manager =
                getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
            val clip = manager.primaryClip ?: return null
            if (clip.itemCount == 0) return null
            clip.getItemAt(0).coerceToText(this)?.toString()?.trim()
        } catch (_: Throwable) {
            null
        }
    }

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
