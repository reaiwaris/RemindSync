package app.remindsync.remindsync

import android.app.Activity
import android.app.Application
import android.os.Bundle
import android.os.Handler
import android.os.Looper

/**
 * 应用级前台状态：任意 Activity 在前台时收起悬浮快捷按钮，退到后台再恢复。
 *
 * 手机端在应用内已经有「今日 / 逾期 / 接下来」的完整视图，按钮盖在上面只会
 * 挡内容。用 Activity 计数而不是只看 MainActivity，是为了快速添加、强提醒
 * 这些独立 Activity 出现时也不把按钮叠在它们上面。
 */
class RemindSyncApp : Application() {
    private var resumed = 0
    private val main = Handler(Looper.getMainLooper())
    private val restore = Runnable {
        if (resumed == 0) QuickButtonService.setAppVisible(this, false)
    }

    override fun onCreate() {
        super.onCreate()
        registerActivityLifecycleCallbacks(object : ActivityLifecycleCallbacks {
            override fun onActivityResumed(activity: Activity) {
                resumed += 1
                main.removeCallbacks(restore)
                QuickButtonService.setAppVisible(this@RemindSyncApp, true)
            }

            override fun onActivityPaused(activity: Activity) {
                if (resumed > 0) resumed -= 1
                main.removeCallbacks(restore)
                // 切页面 / 旋转 / 系统弹窗可能瞬间没有 resumed Activity；
                // 等一小会儿再恢复，避免按钮在应用内闪一下。
                main.postDelayed(restore, 320L)
            }

            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
            override fun onActivityStarted(activity: Activity) {}
            override fun onActivityStopped(activity: Activity) {}
            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
            override fun onActivityDestroyed(activity: Activity) {}
        })
    }
}
