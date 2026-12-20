package app.remindsync.remindsync

import android.app.Activity
import android.app.TimePickerDialog
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.provider.Settings
import android.text.InputType
import android.view.Gravity
import android.view.LayoutInflater
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.ImageView
import android.view.inputmethod.InputMethodManager
import android.widget.TextView
import android.widget.Toast
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/**
 * 悬浮的「快捷添加」卡：不用进应用就能把那段文字收成任务。
 *
 * 卡片上有：可编辑的标题、时间按钮（点开改时间）、铃铛按钮（点开改提前量）、
 * 添加、关闭。点添加后任务被写进 filesDir/pending_clip_tasks.json，
 * 应用下次启动或回到前台时读走并落库。
 */
object QuickAddOverlay {

    private var view: View? = null
    private var params: WindowManager.LayoutParams? = null
    private var task: QuickTask? = null

    /** 一次识别可能拆出多条候选：点「添加」会一起收下。 */
    private var batch: List<QuickTask> = emptyList()
    private var due: Calendar = Calendar.getInstance()
    private var remindMinutes: Int = 5
    private var onClosed: (() -> Unit)? = null
    private var editableTitle = false

    private val stamp = SimpleDateFormat("yyyy-MM-dd", Locale.US)
    private val clock = SimpleDateFormat("HH:mm", Locale.US)


    /** 悬浮卡上的固定文案：由 Flutter 按当前语言写进来，缺省用中文。 */
    private fun label(context: Context, key: String, fallback: String): String {
        val prefs = context.getSharedPreferences("remindsync_quick_labels", Context.MODE_PRIVATE)
        return prefs.getString(key, null) ?: fallback
    }

    fun show(context: Context, parsed: QuickTask) {
        showCandidates(context, listOf(parsed))
    }

    /** 边缘悬浮按钮的加号：空白标题、不自动消失，保存后通知 Flutter 落库。 */
    fun showNew(context: Context, onClosed: (() -> Unit)? = null) {
        val at = System.currentTimeMillis() + 60 * 60 * 1000L
        showCandidates(
            context,
            listOf(QuickTask("", at)),
            editable = true,
            autoHideMs = null,
            onClosed = onClosed,
        )
    }

    /** 一张卡最多收下一批候选（多行文字拆出来的多条任务）。 */
    fun showCandidates(
        context: Context,
        tasks: List<QuickTask>,
        editable: Boolean = false,
        autoHideMs: Long? = 5_000L,
        onClosed: (() -> Unit)? = null,
    ) {
        if (tasks.isEmpty()) return
        val firstTask = tasks.first()
        if (!Settings.canDrawOverlays(context)) {
            Toast.makeText(
                context,
                "需要「显示在其他应用上层」权限才能弹快捷添加",
                Toast.LENGTH_LONG,
            ).show()
            runCatching {
                context.startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        android.net.Uri.parse("package:${context.packageName}"),
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
            }
            return
        }
        dismiss()
        this.onClosed = onClosed
        editableTitle = editable
        batch = tasks
        task = firstTask
        due = Calendar.getInstance().apply { timeInMillis = firstTask.at }

        val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val v = LayoutInflater.from(context).inflate(R.layout.overlay_quick_add, null)

        val title = v.findViewById<EditText>(R.id.oa_title)
        if (editable) {
            title.setText("")
            title.hint = label(context, "newTitle", "输入待办标题")
            title.inputType = InputType.TYPE_CLASS_TEXT
        } else {
            title.setText(firstTask.title)
            title.inputType = InputType.TYPE_NULL
            title.isFocusable = false
            title.isFocusableInTouchMode = false
        }

        val noteView = v.findViewById<TextView>(R.id.oa_note)
        val more = tasks.size - 1
        val noteText = buildString {
            if (firstTask.note.isNotBlank()) append(firstTask.note)
            if (more > 0) {
                if (isNotEmpty()) append(" · ")
                append(
                    label(context, "batch", "另有 {n} 条会一起添加")
                        .replace("{n}", more.toString()),
                )
            }
        }
        if (noteText.isNotBlank()) {
            noteView.text = noteText
            noteView.visibility = View.VISIBLE
        }

        val timeButton = v.findViewById<TextView>(R.id.oa_time)
        val bellButton = v.findViewById<TextView>(R.id.oa_remind)
        val add = v.findViewById<TextView>(R.id.oa_add)
        add.text = label(context, "add", "添加")
        val close = v.findViewById<TextView>(R.id.oa_close)
        close.text = label(context, "close", "×")
        close.setOnClickListener { dismiss() }


        fun refresh() {
            val day = SimpleDateFormat("M月d日", Locale.CHINA).format(Date(due.timeInMillis))
            // 设计稿：一行「10月19日 8:30」，铃铛旁边只有数量。
            timeButton.text = "$day ${clock.format(Date(due.timeInMillis))}"
            bellButton.text = if (remindMinutes == 0) "0" else "1"
        }
        refresh()

        timeButton.setOnClickListener {
            // 先选日期（明天/下周都在这），再选时间。
            val ctx = context
            val picker = android.app.DatePickerDialog(
                ctx,
                { _, year, month, dayOfMonth ->
                    due.set(Calendar.YEAR, year)
                    due.set(Calendar.MONTH, month)
                    due.set(Calendar.DAY_OF_MONTH, dayOfMonth)
                    TimePickerDialog(ctx, { _, h, m ->
                        due.set(Calendar.HOUR_OF_DAY, h)
                        due.set(Calendar.MINUTE, m)
                        refresh()
                    }, due.get(Calendar.HOUR_OF_DAY), due.get(Calendar.MINUTE), true).show()
                },
                due.get(Calendar.YEAR),
                due.get(Calendar.MONTH),
                due.get(Calendar.DAY_OF_MONTH),
            )
            picker.show()
        }

        bellButton.setOnClickListener {
            // 0 / 5 / 10 / 30 / 60 循环，够用又不啰嗦。
            val order = intArrayOf(0, 5, 10, 30, 60)
            val index = order.indexOf(remindMinutes).let { if (it < 0) 0 else it }
            remindMinutes = order[(index + 1) % order.size]
            refresh()
        }


        // 剪贴板识别出的标题不可改，点标题打开时间选择；
        // 悬浮窗加号是空白标题，保留输入光标和键盘。
        if (!editable) title.setOnClickListener { timeButton.performClick() }

        add.setOnClickListener {
            val text = title.text.toString().trim()
            if (text.isEmpty()) {
                Toast.makeText(context, "标题不能为空", Toast.LENGTH_SHORT).show()
                return@setOnClickListener
            }
            val items = batch.toMutableList()
            if (items.isEmpty()) items.add(QuickTask(text, due.timeInMillis))
            // 卡片上改的标题/时间只作用于第一条；其余候选保留各自识别出的时间。
            items[0] = items[0].copy(title = text, at = due.timeInMillis)
            val base = System.currentTimeMillis().toInt()
            for ((index, item) in items.withIndex()) {
                save(context, item.title, item.at, remindMinutes, item.note)
                // 立刻把提醒排上：用户可能不会再打开应用。
                QuickReminder.schedule(
                    context,
                    base + index,
                    item.title,
                    item.at,
                    remindMinutes,
                )
            }
            val message = if (items.size == 1) {
                "已添加：$text"
            } else {
                label(context, "addedCount", "已添加 {n} 条")
                    .replace("{n}", items.size.toString())
            }
            Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
            QuickButtonService.requestDartRefresh()
            dismiss()
        }

        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            android.graphics.PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            y = 160
            if (editable) {
                softInputMode = WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE or
                    WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
            }
        }

        // 剪贴板识别卡 5 秒没人理就收起；加号打开的输入卡等用户操作。
        if (autoHideMs != null && autoHideMs > 0) {
            val hideLater = Runnable { dismiss() }
            android.os.Handler(android.os.Looper.getMainLooper())
                .postDelayed(hideLater, autoHideMs)
            autoHide = hideLater
        }

        try {
            wm.addView(v, lp)
            view = v
            params = lp
            // 弹性弹出来：先缩一点、偏下一点、透明，然后带 overshoot 弹到位。
            val density = context.resources.displayMetrics.density
            v.alpha = 0f
            v.scaleX = 0.9f
            v.scaleY = 0.9f
            v.translationY = 26f * density
            v.animate()
                .alpha(1f)
                .scaleX(1f)
                .scaleY(1f)
                .translationY(0f)
                .setDuration(320L)
                .setInterpolator(android.view.animation.OvershootInterpolator(1.6f))
                .start()
            if (editable) {
                v.post {
                    title.requestFocus()
                    (context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager)
                        ?.showSoftInput(title, InputMethodManager.SHOW_IMPLICIT)
                }
            }
        } catch (error: Exception) {
            Toast.makeText(context, "弹不出悬浮窗：${error.message}", Toast.LENGTH_LONG).show()
        }
    }

    private var autoHide: Runnable? = null

    fun dismiss() {
        autoHide?.let { android.os.Handler(android.os.Looper.getMainLooper()).removeCallbacks(it) }
        autoHide = null
        val v = view ?: return
        val ctx = v.context
        try {
            (ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(v)
        } catch (_: Exception) {
        }
        view = null
        params = null
        batch = emptyList()
        editableTitle = false
        val closed = onClosed
        onClosed = null
        closed?.invoke()
    }

    /** 追加到队列文件；Flutter 端读完会清空。 */
    private fun save(context: Context, title: String, at: Long, remind: Int, note: String) {
        val file = File(context.filesDir, "pending_clip_tasks.json")
        val entry = org.json.JSONObject()
            .put("title", title)
            .put("note", note)
            .put("dueAt", at)
            .put("remindMinutes", remind)
            .put("createdAt", System.currentTimeMillis())
        val array = org.json.JSONArray()
        if (file.exists()) {
            runCatching {
                val old = org.json.JSONArray(file.readText())
                for (i in 0 until old.length()) array.put(old.get(i))
            }
        }
        array.put(entry)
        file.writeText(array.toString())
        Stamp.touch(context)
    }

    /** 记录一下「最近添加过」，让应用知道该读队列了。 */
    private object Stamp {
        fun touch(context: Context) {
            val marker = File(context.filesDir, "quick_add_dirty")
            runCatching { marker.writeText(System.currentTimeMillis().toString()) }
        }
    }
}
