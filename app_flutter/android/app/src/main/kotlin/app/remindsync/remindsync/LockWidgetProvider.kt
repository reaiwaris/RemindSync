package app.remindsync.remindsync

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.os.Bundle
import android.widget.RemoteViews

/**
 * 锁屏小组件的入口。
 *
 * 注册时挂的是 `widgetCategory="keyguard"`（见 `res/xml/lock_widget_info.xml`），
 * 所以它只出现在**锁屏**的小组件选择器里，不进桌面那个列表。
 *
 * 这里只负责「把 [LockCardNotifier] 算好的那两行画出来」：
 *
 *  * [onUpdate]：系统让刷新（刚添加、尺寸变了、开机）；
 *  * [onAppWidgetOptionsChanged]：用户把它拉大了；
 *  * 其余时候由 [LockCardNotifier] 的闹钟链和 Dart 的数据推送调 [refreshAll]。
 *
 * 画不出来时（数据坏了、资源缺了）退回一张空视图，绝不让系统弹出
 * 「载入窗口小部件时出现问题」。
 */
class LockWidgetProvider : AppWidgetProvider() {

    companion object {
        /** 把锁屏上的所有实例重画一遍。 */
        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, LockWidgetProvider::class.java),
            )
            for (id in ids) manager.updateAppWidget(id, safeViews(context))
        }

        /** 画一张；出错就给空的。 */
        fun safeViews(context: Context): RemoteViews = try {
            LockCardNotifier.buildViews(context)
        } catch (_: Exception) {
            // 数据坏了也不能把小组件变成「载入时出现问题」：画一块空白的。
            emptyViews(context)
        }

        private fun emptyViews(context: Context): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.lock_card)
            views.setInt(R.id.lock_root, "setBackgroundResource", R.drawable.lock_card_bg_none)
            views.setViewVisibility(R.id.lock_row1, android.view.View.GONE)
            views.setViewVisibility(R.id.lock_row2, android.view.View.GONE)
            return views
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, safeViews(context))
        }
        // 系统叫醒我们的时候顺手把闹钟链续上：用户刚把小组件加进来，
        // 这时候可能一条闹钟都还没排。
        LockCardNotifier.sync(context)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        // 用户把它拉大了：重画一次（现在是 wrap 高度，跟着内容走）。
        appWidgetManager.updateAppWidget(appWidgetId, safeViews(context))
    }
}
