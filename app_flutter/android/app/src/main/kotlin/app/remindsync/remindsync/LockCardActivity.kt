package app.remindsync.remindsync

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

/**
 * 锁屏上那张待办卡片：一个**盖在锁屏上**的页面。
 *
 * ## 为什么是页面，不是通知 / 小组件
 *
 *  * 通知的外观由各家系统画（圆角、内边距、字号各不相同），同一份内容在不同
 *    手机上差得很远——用户明确不要；
 *  * 锁屏小组件只有原生 Android 14 支持，ColorOS 这类国产 ROM 还没开放。
 *
 * 所以这里自己画：和强提醒页同一套做法，`setShowWhenLocked(true)` 让页面浮在
 * 锁屏之上。
 *
 * ## 只占一小块
 *
 * 窗口是 `MATCH_PARENT × WRAP_CONTENT`、贴着屏幕上方：卡片以外的区域仍然属于
 * 锁屏，用户照常解锁、下拉通知、看时钟。**绝不能铺满整屏**，那样用户会被卡在
 * 卡片上解不开锁。
 *
 * ## 什么时候来、什么时候走
 *
 * 都由 [LockCardService] 决定（它听着亮屏 / 解锁）：这里只负责把
 * [LockCardNotifier.rowsOf] 算好的那几行画出来。
 *
 * 没有待办时页面直接不显示——这是页面方案相对小组件的最大好处。
 */
class LockCardActivity : Activity() {

    companion object {
        private const val EXTRA_REFRESH = "refresh"

        /** 把卡片挂到锁屏上（已经在显示就给个刷新）。 */
        fun launch(context: Context) {
            val intent = Intent(context, LockCardActivity::class.java)
                .addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_NO_ANIMATION or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP,
                )
            runCatching { context.startActivity(intent) }
        }

        /** 收起卡片。 */
        fun dismiss(context: Context) {
            val intent = Intent(context, LockCardActivity::class.java)
            intent.action = ACTION_FINISH
            runCatching { context.startActivity(intent) }
        }

        const val ACTION_FINISH = "app.remindsync.lockcard.FINISH"
    }

    private var root: View? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 浮在锁屏上：不点亮屏幕（用户只是锁屏，不是闹钟），也不主动要求解锁。
        setShowWhenLocked(true)
        setTurnScreenOn(false)

        window.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
        window.addFlags(WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN)
        // 不加 FLAG_DIM_BEHIND：锁屏后面的壁纸和时钟要照常看得见。
        window.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)

        // 只占屏幕上方一条：宽度铺满、高度跟着内容走。
        val params = window.attributes
        params.height = WindowManager.LayoutParams.WRAP_CONTENT
        params.width = WindowManager.LayoutParams.MATCH_PARENT
        when (LockCardNotifier.positionOf(this)) {
            "center" -> {
                params.gravity = Gravity.CENTER
                params.y = 0
            }
            "bottom" -> {
                params.gravity = Gravity.BOTTOM
                params.y = 0
            }
            else -> {
                params.gravity = Gravity.TOP
                // 给状态栏留出位置（卡片贴着屏幕顶部会压到时间）。
                params.y = topInset()
            }
        }
        window.attributes = params

        if (intent?.action == ACTION_FINISH) {
            finish()
            return
        }
        show()
    }

    override fun onNewIntent(intent: Intent?) {
        super.onNewIntent(intent)
        if (intent?.action == ACTION_FINISH) {
            finish()
            return
        }
        show()
    }

    /** 算一遍现在该显示什么；一条都没有就直接退出。 */
    private fun show() {
        val rows = LockCardNotifier.rowsOf(this, System.currentTimeMillis())
        if (rows.isEmpty()) {
            finish()
            return
        }

        val content = root ?: run {
            val inflated = layoutInflater.inflate(R.layout.lock_card, null)
            // 窗口本身是透明的，根布局要自己带圆角和底色；左右留一点边，
            // 让它在锁屏上不像一条贴边的色带。
            val wrapper = FrameLayout(this)
            wrapper.setPadding(dp(14), dp(6), dp(14), dp(6))
            wrapper.addView(
                inflated,
                FrameLayout.LayoutParams(
                    FrameLayout.LayoutParams.MATCH_PARENT,
                    FrameLayout.LayoutParams.WRAP_CONTENT,
                ),
            )
            setContentView(wrapper)
            root = inflated
            inflated
        }

        val dark = LockCardNotifier.isDarkStyle(this)
        val ink = if (dark) INK_DARK else INK_LIGHT
        content.setBackgroundResource(LockCardNotifier.backgroundResOf(this, dark))

        bind(content, rows, ink)
        // 点一下进应用（先收起卡片，免得回到锁屏时它还挂着）。
        content.setOnClickListener {
            finish()
            startActivity(
                Intent(this, MainActivity::class.java)
                    .addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP,
                    ),
            )
        }
        // 上滑收起：系统在锁屏上给的手势提示就是「上滑」，这里跟上它，
        // 用户上滑一下就能回到锁屏时钟，而不是被一张卡片堵着。
        content.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downY = event.y
                    false // 交回给点击事件
                }
                MotionEvent.ACTION_UP -> {
                    if (downY - event.y > swipeThreshold()) {
                        finish()
                        true
                    } else {
                        false
                    }
                }
                else -> false
            }
        }
    }

    /** 上一次按下的位置，用来判断是不是「往上滑」。 */
    private var downY = 0f

    private fun swipeThreshold(): Int = dp(48)

    private fun bind(view: View, rows: List<LockCardNotifier.CardRow>, ink: Int) {
        val ids = intArrayOf(
            R.id.lock_row1, R.id.lock_row2, R.id.lock_row3, R.id.lock_row4, R.id.lock_row5,
        )
        val bars = intArrayOf(
            R.id.lock1_bar, R.id.lock2_bar, R.id.lock3_bar, R.id.lock4_bar, R.id.lock5_bar,
        )
        val titles = intArrayOf(
            R.id.lock1_title, R.id.lock2_title, R.id.lock3_title, R.id.lock4_title, R.id.lock5_title,
        )
        val times = intArrayOf(
            R.id.lock1_time, R.id.lock2_time, R.id.lock3_time, R.id.lock4_time, R.id.lock5_time,
        )

        for (index in ids.indices) {
            val rowView = view.findViewById<View>(ids[index])
            val row = rows.getOrNull(index)
            if (row == null) {
                rowView.visibility = View.GONE
                continue
            }
            rowView.visibility = View.VISIBLE
            val color = if (row.highlight) ACCENT else ink
            view.findViewById<TextView>(titles[index]).apply {
                text = row.title
                setTextColor(color)
            }
            view.findViewById<TextView>(times[index]).apply {
                text = row.time
                setTextColor(color)
            }
            // 色胶囊是用 ImageView + tint 画的：改 tint 而不是背景色，圆角才保得住。
            view.findViewById<ImageView>(bars[index]).setColorFilter(row.barColor)
        }
    }

    private fun topInset(): Int {
        val id = resources.getIdentifier("status_bar_height", "dimen", "android")
        return if (id > 0) resources.getDimensionPixelSize(id) else dp(24)
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()
}

/** 卡面上的字色：浅色底用近黑、深色底用近白（和应用里的卡面同一套）。 */
private val INK_LIGHT = Color.parseColor("#151515")
private val INK_DARK = Color.parseColor("#F2F2F2")

/** 强调色：最近那一条的标题和时间用它。 */
private val ACCENT = Color.parseColor("#F0A020")
