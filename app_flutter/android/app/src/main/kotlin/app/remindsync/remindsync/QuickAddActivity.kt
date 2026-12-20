package app.remindsync.remindsync

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 独立「快速添加」页：和主界面的 + 打开的是同一张 [ComposerSheet]。
 *
 * 它不启动 MainActivity，也不露出任务列表：整个 Activity 透明，只跑一个
 * 独立的 Flutter 入口 `quickAddMain`，画这张底部添加纸。桌面快捷方式
 * 「快速添加」和边缘悬浮弹窗的 + 都走这里——两边看到的完全是同一套 UI。
 */
class QuickAddActivity : FlutterActivity() {

    companion object {
        /** Dart 侧 `main.dart` 的入口函数名。 */
        const val DART_ENTRYPOINT = "quickAddMain"
        const val CHANNEL = "app.remindsync/quickaddactivity"

        /** MainActivity 如果还活着：保存后让它重新读库并排同步。 */
        @Volatile
        var onSaved: (() -> Unit)? = null
    }

    override fun getDartEntrypointFunctionName(): String = DART_ENTRYPOINT

    /** 只画底部添加纸；其余区域必须透出下面的应用 / 桌面。 */
    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode =
        FlutterActivityLaunchConfigs.BackgroundMode.transparent

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setDimAmount(0f)
        window.statusBarColor = android.graphics.Color.TRANSPARENT
        window.navigationBarColor = android.graphics.Color.TRANSPARENT
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            window.setSoftInputMode(
                WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE or
                    WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE,
            )
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saved" -> {
                        onSaved?.invoke()
                        result.success(true)
                    }
                    "finish" -> {
                        result.success(true)
                        finish()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        // 悬浮弹窗的 + 打开本页时按钮先藏起来；这一页收起后恢复。
        QuickButtonService.instance?.showButtonAfterOverlay()
        super.onDestroy()
    }
}
