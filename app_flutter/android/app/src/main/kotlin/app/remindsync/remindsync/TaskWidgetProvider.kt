package app.remindsync.remindsync

import android.app.PendingIntent
import android.graphics.Color
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject

/**
 * 桌面小组件：今天还剩几件、都是什么。
 *
 * 为什么不直接在 Kotlin 里读数据库：任务是 sqflite 写的 SQLite，表和路径都属于
 * Flutter 那一侧，Kotlin 直接读等于把两边的表结构焊死。所以 Dart 每次数据变化后
 * 写一份极小的快照到 SharedPreferences（只有标题、时间、优先级），小组件只认快照
 * ——只读、单向，快照坏了顶多显示成空，不影响主程序。
 *
 * 两个尺寸共用一个 Provider，按实例的尺寸选布局：1×4、4×2
 * 加副标题。每行在自己那张布局里有独立的 id（RemoteViews 就是按 id 找控件的，
 * 几行共用一组 id 会把字全写到同一行上）。
 */
open class TaskWidgetProvider : AppWidgetProvider() {

    companion object {
        private const val PREFS = "FlutterSharedPreferences"
        private const val KEY = "flutter.widget_snapshot"

        /** 每个尺寸（子类）对应的布局；刷新要逐个来。 */
        private val COMPONENTS = listOf(
            TaskWidget1x4::class.java to R.layout.widget_tasks_1x4,
            TaskWidget4x2::class.java to R.layout.widget_tasks_4x2,
        )

        /** Flutter 写好快照之后调一下，桌面上所有实例立刻重画。 */
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            for ((component, layout) in COMPONENTS) {
                val ids = manager.getAppWidgetIds(ComponentName(context, component))
                for (id in ids) manager.updateAppWidget(id, buildViews(context, id, layout))
            }
        }

        /**
         * 组件属于哪个尺寸是注册时决定的：拖大之后仍然应该是注册时的布局，
         * 不能按实例的宽高临时换一个样子。每个子类强制自己的布局。
         */
        private fun layoutFor(provider: AppWidgetProvider): Int? = when (provider) {
            is TaskWidget1x4 -> R.layout.widget_tasks_1x4
            is TaskWidget4x2 -> R.layout.widget_tasks_4x2
            else -> null
        }

        private fun buildViews(context: Context, id: Int, forcedLayout: Int? = null): RemoteViews {
            val manager = AppWidgetManager.getInstance(context)
            val options = manager.getAppWidgetOptions(id)
            val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 110)
            val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 110)
            val layout = forcedLayout ?: when {
                height < 90 -> R.layout.widget_tasks_1x4
                width >= 250 && height >= 250 -> R.layout.widget_tasks_4x2
                else -> R.layout.widget_tasks_4x2
            }

            val views = RemoteViews(context.packageName, layout)
            val snapshot = readSnapshot(context)
        // 界面语言由 Flutter 翻译好放在快照里；没有就用内置中文。
        val strings = snapshot.optJSONObject("strings") ?: JSONObject()
            if (layout == R.layout.widget_tasks_4x2) {
                // 4×2：五行列表；最近逾期在前，今天按时间排。
                val list = snapshot.optJSONArray("list") ?: JSONArray()
                val prefixes = arrayOf("hero", "row1", "row2", "row3", "row4")
                for ((index, prefix) in prefixes.withIndex()) {
                    val row = list.optJSONObject(index)
                    if (row == null) {
                        clearListRow(views, prefix)
                    } else {
                        fillListRow(views, prefix, row)
                    }
                }
                if (list.length() == 0) {
                    views.setTextViewText(
                        R.id.hero_title,
                        if (snapshot.length() == 0) {
                            strings.optString("emptyApp", "打开一次 RemindSync")
                        } else {
                            strings.optString("emptyToday", "今天没有待办")
                        },
                    )
                    views.setTextViewText(R.id.hero_meta, "")
                }
            } else {
                val hero = snapshot.optJSONObject("hero")
                if (hero == null) {
                    fillPlaceholder(views, layout, snapshot)
                } else {
                    fillCard(views, "hero", hero)
                }
            }

            val launch = Intent(context, MainActivity::class.java)
                .setFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            val pending = PendingIntent.getActivity(
                context,
                0,
                launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_root, pending)
            applyStyle(context, views, layout, readStyle(context, layout))
            if (layout == R.layout.widget_tasks_4x2) {
                highlightOverdue(views, snapshot)
            }
            return views
        }

        private data class WidgetStyle(
            val background: String,
            val frost: Int,
            val showPriority: Boolean,
            val radius: Int,
        )

        private fun readStyle(context: Context, layout: Int): WidgetStyle {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val size = when (layout) {
                R.layout.widget_tasks_1x4 -> "1x4"
                R.layout.widget_tasks_4x2 -> "4x2"
                else -> "4x2"
            }
            fun pref(key: String): String? =
                prefs.getString("flutter.widget_${size}_$key", null)
                    ?: prefs.getString("flutter.widget_$key", null)
            val background = pref("background") ?: if (size == "4x2") "dark" else "system"
            val rawFrost = pref("frost")?.toIntOrNull() ?: 70
            val frost = (rawFrost / 10) * 10
            val showPriority = (pref("show_priority") ?: "1") != "0"
            val rawRadius = pref("radius")?.toIntOrNull() ?: 18
            return WidgetStyle(
                background = if (background in setOf("system", "light", "dark", "glass")) background else "system",
                frost = if (frost in 10..90) frost else 70,
                showPriority = showPriority,
                radius = rawRadius.coerceIn(8, 24),
            )
        }

        private fun applyStyle(
            context: Context,
            views: RemoteViews,
            layout: Int,
            style: WidgetStyle,
        ) {
            val small = layout == R.layout.widget_tasks_1x4
            // 1×4 保留原来的独立卡片；4×2 是一块圆角大卡，
            // 底色统一画在 widget_root 上。
            val unified = layout != R.layout.widget_tasks_1x4
            val cards = if (layout == R.layout.widget_tasks_1x4) {
                intArrayOf(R.id.hero_card)
            } else {
                intArrayOf()
            }
            // 4×2 的底色和圆角都在 root 上；1×4 保持原来的小卡。
            if (unified) {
                views.setInt(
                    R.id.widget_bg_view,
                    "setBackgroundResource",
                    widgetRootBgRes(context, style),
                )
            }
            when (style.background) {
                "light", "dark" -> {
                    val light = style.background == "light"
                    if (!unified) {
                        val cardRes = if (light) {
                            R.drawable.widget_card_light_small
                        } else {
                            R.drawable.widget_card_dark_small
                        }
                        for (id in cards) views.setInt(id, "setBackgroundResource", cardRes)
                    }
                    applyTextColors(views, layout, dark = !light)
                }
                "glass" -> {
                    if (!unified) {
                        val cardRes = glassCardRes(style.frost, small = true)
                        for (id in cards) views.setInt(id, "setBackgroundResource", cardRes)
                    }
                }
            }
            if (!style.showPriority) {
                val prefixes = when (layout) {
                    R.layout.widget_tasks_1x4 -> arrayOf("hero")
                    R.layout.widget_tasks_4x2 -> arrayOf("hero", "row1", "row2", "row3", "row4")
                    else -> arrayOf("hero")
                }
                for (prefix in prefixes) {
                    for (bar in barIds(prefix)) views.setViewVisibility(bar, View.GONE)
                }
            }
        }

        /** 统一卡片根背景：支持 12 / 18 / 26 三档圆角；未知资源退回默认。 */
        private fun widgetRootBgRes(context: Context, style: WidgetStyle): Int {
            val suffix = "_r${style.radius.coerceIn(8, 24)}"
            val base = when (style.background) {
                "light" -> "widget_bg_light"
                "dark" -> "widget_bg_dark"
                "glass" -> "widget_card_glass_${style.frost}"
                else -> "widget_bg"
            }
            val resources = context.resources
            var id = resources.getIdentifier(base + suffix, "drawable", context.packageName)
            if (id == 0) id = resources.getIdentifier(base, "drawable", context.packageName)
            return id
        }

        private fun glassCardRes(frost: Int, small: Boolean): Int {
            val level = (frost / 10) * 10
            return if (small) when (level) {
                10 -> R.drawable.widget_card_glass_10_small
                20 -> R.drawable.widget_card_glass_20_small
                30 -> R.drawable.widget_card_glass_30_small
                40 -> R.drawable.widget_card_glass_40_small
                50 -> R.drawable.widget_card_glass_50_small
                60 -> R.drawable.widget_card_glass_60_small
                70 -> R.drawable.widget_card_glass_70_small
                80 -> R.drawable.widget_card_glass_80_small
                else -> R.drawable.widget_card_glass_90_small
            } else when (level) {
                10 -> R.drawable.widget_card_glass_10
                20 -> R.drawable.widget_card_glass_20
                30 -> R.drawable.widget_card_glass_30
                40 -> R.drawable.widget_card_glass_40
                50 -> R.drawable.widget_card_glass_50
                60 -> R.drawable.widget_card_glass_60
                70 -> R.drawable.widget_card_glass_70
                80 -> R.drawable.widget_card_glass_80
                else -> R.drawable.widget_card_glass_90
            }
        }

        private fun applyTextColors(views: RemoteViews, layout: Int, dark: Boolean) {
            val title = Color.parseColor(if (dark) "#F2F2F2" else "#0A0A0A")
            val dim = Color.parseColor(if (dark) "#9A9A9A" else "#8A8A8A")
            val titleIds: IntArray
            val dimIds: IntArray
            when (layout) {
                R.layout.widget_tasks_1x4 -> {
                    titleIds = intArrayOf(R.id.hero_title)
                    dimIds = intArrayOf(R.id.hero_meta, R.id.hero_count, R.id.hero_list)
                }
                R.layout.widget_tasks_4x2 -> {
                    // 标题和时间同色，和参考图一样是白字/黑字。
                    titleIds = intArrayOf(
                        R.id.hero_title, R.id.hero_meta,
                        R.id.row1_title, R.id.row1_meta,
                        R.id.row2_title, R.id.row2_meta,
                        R.id.row3_title, R.id.row3_meta,
                        R.id.row4_title, R.id.row4_meta,
                    )
                    dimIds = intArrayOf()
                }
                else -> {
                    titleIds = intArrayOf(R.id.hero_title)
                    dimIds = intArrayOf(R.id.hero_meta, R.id.hero_count, R.id.hero_list)
                }
            }
            for (id in titleIds) views.setTextColor(id, title)
            for (id in dimIds) views.setTextColor(id, dim)
        }

        /** 一行／一张卡的内容：标题、时间、提醒数、清单名、优先级色条。 */
        private fun fillCard(views: RemoteViews, prefix: String, row: JSONObject) {
            views.setTextViewText(titleId(prefix), row.optString("title"))

            val meta = row.optString("meta")
            views.setTextViewText(metaId(prefix), meta)
            views.setViewVisibility(metaId(prefix), if (meta.isEmpty()) View.GONE else View.VISIBLE)

            val count = row.optInt("count", 0)
            val countVisible = if (count > 0) View.VISIBLE else View.GONE
            views.setTextViewText(countId(prefix), if (count > 0) count.toString() else "")
            views.setViewVisibility(countId(prefix), countVisible)
            views.setViewVisibility(bellId(prefix), countVisible)
            // 和应用卡片一样：逾期用警告三角，正常用时钟。
            val overdue = row.optBoolean("overdue")
            views.setViewVisibility(
                warnId(prefix),
                if (overdue && meta.isNotEmpty()) View.VISIBLE else View.GONE,
            )
            views.setViewVisibility(
                clockId(prefix),
                if (!overdue && meta.isNotEmpty()) View.VISIBLE else View.GONE,
            )

            // 清单已经移除：不再显示清单名，也不再显示那个箱子（收件箱）图标。
            views.setViewVisibility(listId(prefix), View.GONE)
            views.setViewVisibility(inboxId(prefix), View.GONE)
            // 强提醒只改颜色：把那颗铃铛染红，和应用内卡片一致。
            val strong = row.optBoolean("strong", false)
            // 注意：ImageView.clearColorFilter() 不接受参数，用 setInt 传 0 会让
            // RemoteViews 在 apply 时抛异常 —— 桌面就会显示「加载小组件时出现问题」。
            // 所以「没有强提醒」时用透明滤镜，而不是 clearColorFilter。
            val bellColor = if (strong) Color.parseColor("#E5484D") else Color.TRANSPARENT
            views.setInt(bellId(prefix), "setColorFilter", bellColor)

            // 用户可以在外观里改四个优先级颜色，快照里带了十六进制值：
            // 有就用它直接画，没有才退回内置的几档。
            val customColor = row.optString("priorityColor")
            if (customColor.startsWith("#") && customColor.length == 7) {
              val color = android.graphics.Color.parseColor(customColor)
              // setColorFilter 只给 ImageView 的圆角形状染色；
              // 用 setBackgroundColor 会把圆角整个替换成直角矩形。
              for (bar in barIds(prefix)) {
                views.setInt(bar, "setColorFilter", color)
              }
            }

            val wanted = when (row.optString("priority")) {
                "high" -> 0
                "medium" -> 1
                "low" -> 2
                else -> 3
            }
            for ((slot, barId) in barIds(prefix).withIndex()) {
                views.setViewVisibility(barId, if (slot == wanted) View.VISIBLE else View.GONE)
            }
        }

        /** 4×2 的五行：色条 + 标题 + 时间。 */
        private fun fillListRow(views: RemoteViews, prefix: String, row: JSONObject) {
            views.setTextViewText(titleId(prefix), row.optString("title"))
            views.setTextViewText(metaId(prefix), row.optString("clock"))
            val wanted = when (row.optString("priority")) {
                "high" -> 0
                "medium" -> 1
                "low" -> 2
                else -> 3
            }
            for ((slot, barId) in barIds(prefix).withIndex()) {
                views.setViewVisibility(barId, if (slot == wanted) View.VISIBLE else View.GONE)
            }
            val customColor = row.optString("priorityColor")
            if (customColor.startsWith("#") && customColor.length == 7) {
                val color = Color.parseColor(customColor)
                for (bar in barIds(prefix)) views.setInt(bar, "setColorFilter", color)
            }
        }

        /** 行不够五行时保留位置，但清空内容。 */
        private fun clearListRow(views: RemoteViews, prefix: String) {
            views.setTextViewText(titleId(prefix), "")
            views.setTextViewText(metaId(prefix), "")
            for (bar in barIds(prefix)) views.setViewVisibility(bar, View.GONE)
        }

        /** 逾期的行和参考图一样用橙色标题/时间，放在全局文字色之后覆盖。 */
        private fun highlightOverdue(views: RemoteViews, snapshot: JSONObject) {
            val list = snapshot.optJSONArray("list") ?: return
            val prefixes = arrayOf("hero", "row1", "row2", "row3", "row4")
            val accent = Color.parseColor("#F0A020")
            for ((index, prefix) in prefixes.withIndex()) {
                val row = list.optJSONObject(index) ?: continue
                if (!row.optBoolean("overdue")) continue
                views.setTextColor(titleId(prefix), accent)
                views.setTextColor(metaId(prefix), accent)
            }
        }

        private fun fillPlaceholder(views: RemoteViews, layout: Int, snapshot: JSONObject) {
            val strings = snapshot.optJSONObject("strings") ?: JSONObject()
            val empty = snapshot.length() == 0
            val title = if (empty) strings.optString("emptyApp", "打开一次 RemindSync")
        else strings.optString("emptyToday", "今天没有安排了")
            val meta = if (empty) strings.optString("emptyMeta", "读一次数据就会显示最近的清单")
        else strings.optString("emptyTomorrow", "明天也没有安排")
            views.setTextViewText(titleId("hero"), title)
            views.setTextViewText(metaId("hero"), meta)
            views.setViewVisibility(clockId("hero"), View.GONE)
            views.setViewVisibility(warnId("hero"), View.GONE)
            views.setViewVisibility(bellId("hero"), View.GONE)
            // 占位态同样不显示箱子。
            runCatching { views.setViewVisibility(inboxId("hero"), View.GONE) }
            views.setViewVisibility(countId("hero"), View.GONE)
            views.setViewVisibility(inboxId("hero"), View.GONE)
            views.setViewVisibility(listId("hero"), View.GONE)
        }


        private fun titleId(prefix: String): Int = when (prefix) {
            "hero" -> R.id.hero_title
            "row1" -> R.id.row1_title
            "row2" -> R.id.row2_title
            "row3" -> R.id.row3_title
            else -> R.id.row4_title
        }

        private fun metaId(prefix: String): Int = when (prefix) {
            "hero" -> R.id.hero_meta
            "row1" -> R.id.row1_meta
            "row2" -> R.id.row2_meta
            "row3" -> R.id.row3_meta
            else -> R.id.row4_meta
        }

        private fun clockId(prefix: String): Int = R.id.hero_clock

        private fun bellId(prefix: String): Int = R.id.hero_bell

        private fun countId(prefix: String): Int = R.id.hero_count

        private fun inboxId(prefix: String): Int = R.id.hero_inbox

        private fun warnId(prefix: String): Int = R.id.hero_warn

        private fun listId(prefix: String): Int = R.id.hero_list

        private fun barIds(prefix: String): IntArray = when (prefix) {
            "hero" -> intArrayOf(
                R.id.hero_bar_high, R.id.hero_bar_medium, R.id.hero_bar_low, R.id.hero_bar_none,
            )
            "row1" -> intArrayOf(
                R.id.row1_bar_high, R.id.row1_bar_medium, R.id.row1_bar_low, R.id.row1_bar_none,
            )
            "row2" -> intArrayOf(
                R.id.row2_bar_high, R.id.row2_bar_medium, R.id.row2_bar_low, R.id.row2_bar_none,
            )
            "row3" -> intArrayOf(
                R.id.row3_bar_high, R.id.row3_bar_medium, R.id.row3_bar_low, R.id.row3_bar_none,
            )
            else -> intArrayOf(
                R.id.row4_bar_high, R.id.row4_bar_medium, R.id.row4_bar_low, R.id.row4_bar_none,
            )
        }

        /** 原生自己的偏好：Flutter 通过 channel 直接送过来，不依赖它的文件布局。 */
        private const val OWN_PREFS = "remindsync_widget"
        private const val OWN_KEY = "snapshot"

        fun saveSnapshot(context: Context, payload: String) {
            context.getSharedPreferences(OWN_PREFS, Context.MODE_PRIVATE)
                .edit()
                .putString(OWN_KEY, payload)
                .apply()
        }

        /**
         * 先读原生自己存的那份（可靠），没有再退回 shared_preferences 的文件。
         *
         * 两份都不存在时返回空对象——界面会显示「还没有数据」，而不是「今天没有
         * 待办」：这两种状态必须分得清，否则排查时根本不知道卡在哪。
         */
        private fun readSnapshot(context: Context): JSONObject {
            val own = context.getSharedPreferences(OWN_PREFS, Context.MODE_PRIVATE)
                .getString(OWN_KEY, null)
            val legacy = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(KEY, null)
            val raw = own ?: legacy ?: return JSONObject()
            return try {
                JSONObject(raw)
            } catch (_: Exception) {
                JSONObject()
            }
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (id in appWidgetIds) {
            // 任何一步出错都不要把「载入窗口小部件时出现问题」丢给用户：
            // 退回到那张只有标题的初始布局，至少看得出这是什么小组件。
            val views = try {
                buildViews(context, id, layoutFor(this))
            } catch (error: Exception) {
                fallbackViews(context, error)
            }
            appWidgetManager.updateAppWidget(id, views)
        }
    }

    /** 出错时的兜底：只有标题和一句说明，绝不参与任何会失败的操作。 */
    private fun fallbackViews(context: Context, error: Exception): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_initial)
        views.setTextViewText(R.id.widget_headline, "RemindSync")
        views.setTextViewText(
            R.id.widget_sub,
            "读不到今天的任务：${error.javaClass.simpleName}",
        )
        return views
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        // 用户把它拉大了：换一张能放下更多行的布局。
        appWidgetManager.updateAppWidget(appWidgetId, buildViews(context, appWidgetId, layoutFor(this)))
    }
}

/**
 * 每个尺寸一个空壳类。
 *
 * AndroidManifest 里同一个类只能声明一次，而选择器里要出现两个入口，
 * 就只能是两个类。逻辑全在父类，这里只负责让每个尺寸有自己的组件名。
 */
class TaskWidget1x4 : TaskWidgetProvider()


class TaskWidget4x2 : TaskWidgetProvider()


