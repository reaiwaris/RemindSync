package app.remindsync.remindsync

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.widget.Toast
import java.io.File

/**
 * 「复制一句话就出识别卡」的无障碍服务。
 *
 * ## 只做一件事：识别「复制」
 *
 * 以前这里有三个来源（输入框文字 / 选中的文字 / 整屏文字）。输入框那条在微信、
 * QQ 这类自绘输入框里根本收不到事件，屏幕那条把整屏文字都当成任务，误报多、
 * 还费电——两条都删了。现在只认「复制」，见 [ClipText]。
 *
 * ## 为什么微信里复制经常什么都没有
 *
 * Android 10 起剪贴板只有**前台**应用能读，后台读一律返回 null。所以「在微信里
 * 复制 → 立刻弹卡」只能靠无障碍事件取字，而微信的聊天内容大多是自绘控件 /
 * WebView：长按菜单点「复制」时，
 *
 *  * 有的版本发 `TYPE_VIEW_TEXT_SELECTION_CHANGED`，但 `event.source` 是 null；
 *  * 有的版本在点「复制」之后把选区收起（fromIndex == toIndex），一个字符都
 *    不带；
 *  * 还有的版本什么都不发，只在窗口里重绘。
 *
 * 所以这里把能找到的线索全试一遍（见 [onAccessibilityEvent]）：
 *
 *  1. 选择变化：用 `event.source`（null 时重新取一次）的文本 + from/to 截出选中段；
 *  2. 事件自带的 `event.text`（很多 WebView 只把选中的字放这里）；
 *  3. 点「复制」菜单项（`TYPE_VIEW_CLICKED`，文本是「复制 / Copy」）：把它当成
 *     一次复制，用刚才记下的选区文字；
 *  4. `TYPE_VIEW_TEXT_CHANGED` + `ACTION_COPY`：最直接的「刚复制」信号；
 *  5. 最后再试一次系统剪贴板——大部分 ROM 会拒绝，但少数（含部分 MIUI）给读。
 *
 * 即使 1–5 全落空，**还有一条可靠的路**：应用回到前台时由 Flutter 读一次剪贴板
 * （前台读是被允许的），见 `lib/data/clip_probe.dart`。也就是说「复制 → 切回
 * 应用 → 一秒内出卡」一定有；「复制 → 不切回来也弹」取决于机型和微信版本。
 */
class ClipWatchService : AccessibilityService() {

    private val main = Handler(Looper.getMainLooper())

    // 「复制」这件事没法直接读到剪贴板，所以记住用户最近选中的那段文字：
    // 选择一旦被收起（点「复制」后系统会清掉选区），就把它当作刚复制的内容。
    private var pickedText: String = ""
    private var pickedAt: Long = 0L

    // 拖选择柄会连续发事件：等 350ms 没新事件，再把停下来的选区当成一次复制。
    private var pendingSelection: Runnable? = null

    // 同一段文字 5 秒内只弹一次卡。
    private val copiedDeduper = ClipTextDeduper()

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        // XML 里已经配了一遍，这里再用代码设一遍：部分 ROM（尤其 MIUI）会忽略
        // res/xml 里的 flags，导致事件根本收不到。
        //
        // **packageNames 必须是 null（全部应用）**：一旦写了包名白名单，微信、
        // QQ、浏览器复制的东西就全都收不到——这是「复制后不弹」最常见的配置错误。
        val info = serviceInfo ?: AccessibilityServiceInfo()
        info.eventTypes = AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED or
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED or
            AccessibilityEvent.TYPE_VIEW_CLICKED or
            AccessibilityEvent.TYPE_VIEW_LONG_CLICKED or
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED or
            AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED
        info.feedbackType = AccessibilityServiceInfo.FEEDBACK_GENERIC
        // FLAG_INCLUDE_NOT_IMPORTANT_VIEWS 必须有：微信聊天里的节点大多没被标成
        // 「对无障碍重要」，不开这个开关，选择/复制事件不会送到这里。
        info.flags = AccessibilityServiceInfo.FLAG_INCLUDE_NOT_IMPORTANT_VIEWS or
            AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS or
            AccessibilityServiceInfo.DEFAULT
        info.notificationTimeout = 100
        info.packageNames = null
        serviceInfo = info
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        pendingSelection?.let { main.removeCallbacks(it) }
        pendingSelection = null
        super.onDestroy()
    }

    override fun onInterrupt() {}

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val e = event ?: return
        // 自己应用里的界面不处理：那是在编辑任务，不是从别处复制一段话。
        if (e.packageName == packageName) return
        if (!enabled(this)) return
        // 用户在设置里关掉「根据用户复制来添加」时什么都不做。
        if (!sourceOn(this, SRC_COPY)) return

        when (e.eventType) {
            AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED -> handleSelection(e)

            // 少数应用在文本变化事件里带上 ACTION_COPY：这是最直接的「刚复制」信号。
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> {
                if (e.action == ACTION_COPY) {
                    val copied = nodeText(e) ?: eventText(e) ?: clipboardText()
                    if (copied != null) handleCopied(copied, System.currentTimeMillis())
                }
            }

            // 长按 / 点击「复制」菜单项：微信这类自绘菜单常常只发这一种事件。
            AccessibilityEvent.TYPE_VIEW_CLICKED,
            AccessibilityEvent.TYPE_VIEW_LONG_CLICKED -> {
                if (isCopyMenuClick(e)) {
                    val copied = pickedText.takeIf {
                        it.length >= 2 && System.currentTimeMillis() - pickedAt in 1..10_000
                    } ?: clipboardText()
                    if (copied != null) {
                        pickedText = ""
                        handleCopied(copied, System.currentTimeMillis())
                    }
                }
            }
        }
    }

    /**
     * 文本选择变化：拖选择柄、或者点「复制」之后选区被收起。
     */
    private fun handleSelection(e: AccessibilityEvent) {
        val now = System.currentTimeMillis()
        val full = nodeText(e)
        val selected = selectionText(full, e.fromIndex, e.toIndex) ?: eventText(e)
        if (selected != null && selected.length >= 2) {
            // 记下这段：如果接下来点「复制」把选区收起，或者点的是复制菜单，
            // 都还有字可用。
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
        // 选区被收起（fromIndex == toIndex == -1 或 0）：把刚才记下的那段交出去。
        val picked = pickedText
        pickedText = ""
        if (picked.length >= 2 && now - pickedAt in 1..2500) {
            handleCopied(picked, now)
        }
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
        RecentTexts.remember(this, normalized)
        val tasks = candidates.map { QuickTask(it.title, it.at, it.note) }
        main.post { QuickAddOverlay.showCandidates(this, tasks) }
    }

    /**
     * 事件对应的节点文本。
     *
     * `event.source` 经常是 null（WebView / 自绘控件尤甚），这时只能用事件自己
     * 带的文本。两条都拿不到才返回 null。
     */
    private fun nodeText(e: AccessibilityEvent): String? {
        val fromNode = runCatching { e.source?.text?.toString()?.trim() }.getOrNull()
        if (!fromNode.isNullOrEmpty()) return fromNode
        return null
    }

    /** `event.text` 数组拼起来的文本；没有就返回 null。 */
    private fun eventText(e: AccessibilityEvent): String? {
        val joined = e.text.joinToString(" ").trim()
        return joined.ifEmpty { null }
    }

    /** 选区文本：`from`/`to` 合法时截全文，否则 null（交给调用方兜底）。 */
    private fun selectionText(full: String?, from: Int, to: Int): String? {
        if (full == null) return null
        if (from < 0 || to <= from || to > full.length) return null
        return full.substring(from, to).trim().ifEmpty { null }
    }

    /** 点的是不是「复制」菜单项（中英文都认）。 */
    private fun isCopyMenuClick(e: AccessibilityEvent): Boolean {
        val label = (runCatching { e.source?.text?.toString() }.getOrNull()
            ?: e.text.joinToString(" ")).trim()
        if (label.isEmpty() || label.length > 8) return false
        return COPY_LABELS.any { label == it || label.startsWith(it) }
    }

    /**
     * 直接从系统剪贴板取一次。
     *
     * Android 10+ 后台读不到（返回 null），但少数 ROM 允许无障碍服务读，
     * 所以留着这条：能读到就是最准确的「刚复制」。
     */
    private fun clipboardText(): String? {
        return try {
            val manager = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            val clip = manager?.primaryClip ?: return null
            if (clip.itemCount <= 0) return null
            val text = clip.getItemAt(0)?.coerceToText(this)?.toString()?.trim()
            text?.takeIf { it.length in 2..1000 }
        } catch (_: Exception) {
            null
        }
    }

    companion object {
        /** AccessibilityNodeInfo.ACTION_COPY：部分应用在文本变化事件里带上「复制」动作。 */
        const val ACTION_COPY = 0x00004000

        /** 识别来源：只剩「复制」这一个（另外两个来源已经删掉）。 */
        const val SRC_COPY = "src_copy"

        /** 「复制」菜单项可能出现的文案。 */
        private val COPY_LABELS = listOf("复制", "拷貝", "拷贝", "Copy", "copy")

        /** 当前活着的服务实例。 */
        var instance: ClipWatchService? = null

        /** 用户在设置里关掉这个功能时，这里会返回 false。 */
        fun enabled(context: Context): Boolean {
            val flag = File(context.filesDir, "quick_add_enabled")
            return !flag.exists() || flag.readText().trim() != "0"
        }

        /** 「根据用户复制来添加」开着吗（默认开）。 */
        fun sourceOn(context: Context, key: String): Boolean {
            val prefs = context.getSharedPreferences("remindsync_clip_sources", Context.MODE_PRIVATE)
            return prefs.getBoolean(key, true)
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
