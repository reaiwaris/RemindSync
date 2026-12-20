package app.remindsync.remindsync

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter 与原生之间唯一的一条桥：数据变了，让桌面小组件重画一次。
 *
 * Flutter 侧先写好快照（SharedPreferences 里的 `widget_snapshot`），再调
 * `refresh`；这里只负责在主线程上通知 AppWidgetManager。
 */
class MainActivity : FlutterActivity() {

    private val channelName = "app.remindsync/widgets"

    /// 被强提醒闹钟拉起时带进来的任务 id，交给 Flutter 取走一次。
    private var pendingStrongTaskId: String? = null
    private val reminderChannel = "app.remindsync/reminder"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 语音桥暂时不挂：语音模块已移除，manifest 里也不再声明 RECORD_AUDIO。
        // 挂着它们只会在没人调用时白占两个通道（更糟的是：万一有代码误调
        // `SpeechBridge.start`，会去申请一个已经不存在的权限）。
        // 代码保留，语音回来时把这两行放开即可。
        // SpeechBridge.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        // AudioBridge.attach(this, flutterEngine.dartExecutor.binaryMessenger)

        // 选文件（AI 智能录入）：系统 SAF 选择器，不需要存储权限。
        FileBridge.attach(this, flutterEngine.dartExecutor.binaryMessenger)

        // 剪贴板快捷添加：悬浮窗把任务写进队列文件，这里交给 Flutter 落库。
        val quickAddChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.remindsync/quickadd",
        )
        quickAddChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "popPending" -> {
                        val file = java.io.File(filesDir, "pending_clip_tasks.json")
                        val text = if (file.exists()) file.readText() else "[]"
                        runCatching { file.delete() }
                        result.success(text)
                    }
                    "setEnabled" -> {
                        val on = (call.arguments as? Boolean) ?: true
                        java.io.File(filesDir, "quick_add_enabled")
                            .writeText(if (on) "1" else "0")
                        result.success(true)
                    }
                    "setSources" -> {
                        val map = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        for ((key, value) in map) {
                            if (key is String && value is Boolean) {
                                ClipWatchService.setSource(applicationContext, key, value)
                            }
                        }
                        result.success(true)
                    }
                    "setLabels" -> {
                        val labels = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        val prefs = getSharedPreferences("remindsync_quick_labels", MODE_PRIVATE)
                        val editor = prefs.edit()
                        for ((key, value) in labels) {
                            if (key is String && value is String) editor.putString(key, value)
                        }
                        editor.apply()
                        result.success(true)
                    }
                    "testOverlay" -> {
                        // 用一条示例任务把悬浮卡弹出来：用户在设置里点一下就能
                        // 验证「悬浮窗权限 + 无障碍」这条链路通不通。
                        val sample = QuickTask(
                            "去乌市",
                            System.currentTimeMillis() + 90 * 60 * 1000L,
                        )
                        Handler(Looper.getMainLooper()).post {
                            QuickAddOverlay.show(applicationContext, sample)
                        }
                        result.success(true)
                    }
                    "openAccessibility" -> {
                        ClipWatchService.openSettings(applicationContext)
                        result.success(true)
                    }
                    "accessibilityEnabled" -> {
                        result.success(isAccessibilityOn())
                    }
                    "canOverlay" -> {
                        result.success(android.provider.Settings.canDrawOverlays(this))
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        val payload = call.arguments as? String
                        if (payload != null) {
                            TaskWidgetProvider.saveSnapshot(applicationContext, payload)
                        }
                        Handler(Looper.getMainLooper()).post {
                            TaskWidgetProvider.refresh(applicationContext)
                            result.success(true)
                        }
                    }
                    "refresh" -> {
                        // updateAppWidget 必须在主线程调用。
                        Handler(Looper.getMainLooper()).post {
                            TaskWidgetProvider.refresh(applicationContext)
                            result.success(true)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 锁屏上的待办卡片：Dart 推来候选任务和提前量，原生自己算窗口、
        // 挂上 / 撤下通知，并排下一次闹钟（应用不开也没关系）。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.remindsync/lockcard")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        val payload = call.arguments as? String
                        if (payload != null) {
                            LockCardNotifier.update(applicationContext, payload)
                        }
                        result.success(true)
                    }
                    "cancel" -> {
                        LockCardNotifier.cancel(applicationContext)
                        result.success(true)
                    }
                    "setHours" -> {
                        val hours = call.argument<Number>("hours")?.toInt() ?: 3
                        LockCardNotifier.setHours(applicationContext, hours)
                        result.success(true)
                    }
                    "setStyle" -> {
                        val bg = call.argument<String>("bg")
                        val dark = call.argument<Boolean>("dark")
                        val position = call.argument<String>("position")
                        val scope = call.argument<String>("scope")
                        val radius = call.argument<Number>("radius")?.toInt() ?: 22
                        val opacity = call.argument<Number>("opacity")?.toInt() ?: 100
                        val offset = call.argument<Number>("offset")?.toInt() ?: 0
                        LockCardNotifier.setStyle(applicationContext, bg, dark, position, scope, radius, opacity, offset)
                        result.success(true)
                    }
                    "resume" -> {
                        LockCardNotifier.resume(applicationContext)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        QuickAddActivity.onSaved = {
            Handler(Looper.getMainLooper()).post {
                runCatching { quickAddChannel.invokeMethod("reload", null) }
            }
        }

        // 屏幕边缘的悬浮快捷按钮：Dart 推来今天/逾期快照，原生浮层自己画。
        val quickButtonChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.remindsync/quickbutton",
        )
        quickButtonChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val payload = call.arguments as? String
                    if (payload != null) {
                        QuickButtonService.update(applicationContext, payload)
                    }
                    result.success(true)
                }
                "cancel" -> {
                    QuickButtonService.cancel(applicationContext)
                    result.success(true)
                }
                "resume" -> {
                    QuickButtonService.resume(applicationContext)
                    result.success(true)
                }
                "popCompletions" -> {
                    val file = java.io.File(filesDir, "pending_quick_completions.json")
                    val text = if (file.exists()) file.readText() else "[]"
                    runCatching { file.delete() }
                    result.success(text)
                }
                else -> result.notImplemented()
            }
        }
        QuickButtonService.dartRefresh = {
            Handler(Looper.getMainLooper()).post {
                runCatching { quickButtonChannel.invokeMethod("pending", null) }
            }
        }

        // 「检查更新」里的「打开下载页」：用系统浏览器打开 Gitee 的 release 页。
        // 返回 false 表示没有浏览器 / 地址不合法，Dart 侧给 toast 兜底。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.remindsync/url")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "open" -> {
                        val url = call.arguments as? String
                        if (url.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            try {
                                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                                result.success(true)
                            } catch (error: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 应用内更新：下载路径与安装器。Dart 侧负责下载和进度，这里只回答
        // 「文件写哪里」和「怎么把系统安装界面拉起来」。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ApkInstaller.CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "downloadPath" -> {
                        val name = call.argument<String>("fileName") ?: "RemindSync.apk"
                        try {
                            result.success(
                                ApkInstaller.downloadPath(applicationContext, name),
                            )
                        } catch (error: Exception) {
                            result.error(
                                "path_unavailable",
                                error.message ?: error.javaClass.simpleName,
                                null,
                            )
                        }
                    }
                    "install" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.success("invalid")
                        } else {
                            try {
                                result.success(ApkInstaller.install(this, path))
                            } catch (error: Exception) {
                                result.success("failed")
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 「权限」页：状态由原生查（官方 API），跳转也由原生发 Intent。
        // Dart 侧只负责画，不猜「有没有权限」。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AppPermissions.CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "statuses" -> {
                        // 这里必须兜住异常：`AppPermissions.statuses` 会去问
                        // AccessibilityManager / PowerManager 这些系统服务，
                        // 个别 ROM 上它们会直接抛（MIUI 上尤其常见）。以前没有
                        // try/catch，异常会从平台线程冒出去，整个应用被杀掉——
                        // 表现就是「点设置 → 权限 直接崩」。
                        try {
                            result.success(AppPermissions.statuses(applicationContext))
                        } catch (error: Exception) {
                            result.error(
                                "permissions_unavailable",
                                error.message ?: error.javaClass.simpleName,
                                null,
                            )
                        }
                    }
                    "open" -> {
                        val key = call.arguments as? String
                        if (key == null) {
                            result.success(false)
                        } else {
                            try {
                                result.success(AppPermissions.open(this, key))
                            } catch (error: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 图片存到手机：许可证卡片上的二维码，用户看清了要能存下来。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MediaSaver.CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveImage" -> {
                        val path = call.argument<String>("assetPath")
                        val name = call.argument<String>("displayName")
                        if (path.isNullOrBlank()) {
                            result.success("failed")
                        } else {
                            try {
                                result.success(
                                    MediaSaver.saveAssetImage(
                                        applicationContext,
                                        path,
                                        name ?: "RemindSync-image.png",
                                    ),
                                )
                            } catch (error: Exception) {
                                result.success("failed")
                            }
                        }
                    }
                    "saveBytes" -> {
                        // 卡片是用代码画的，磁盘上没有对应的图片文件：用户点
                        // 「下载图片」时先把卡片渲染成 PNG，再走这条路存进相册。
                        val bytes = call.argument<ByteArray>("bytes")
                        val name = call.argument<String>("displayName")
                        if (bytes == null || bytes.isEmpty()) {
                            result.success("failed")
                        } else {
                            try {
                                result.success(
                                    MediaSaver.saveBytes(
                                        applicationContext,
                                        bytes,
                                        name ?: "RemindSync-image.png",
                                    ),
                                )
                            } catch (error: Exception) {
                                result.success("failed")
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 强提醒页面用的两个原生能力：强震动、关闭页面时退回用户原来的应用。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, reminderChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "vibrateStrong" -> {
                        vibrateStrong(call.arguments)
                        result.success(true)
                    }
                    "stopVibration" -> {
                        stopVibration()
                        result.success(true)
                    }
                    "previewVibration" -> {
                        // 「外观」页里试听某一档节奏：只播一遍。
                        previewVibration(call.arguments)
                        result.success(true)
                    }
                    "scheduleStrong" -> {
                        val taskId = call.argument<String>("taskId")
                        val at = call.argument<Number>("at")?.toLong()
                        val key = call.argument<String>("key") ?: taskId
                        val title = call.argument<String>("title") ?: ""
                        val body = call.argument<String>("body") ?: ""
                        // 任务本身的时间：提醒页显示的就是它，不是提前量那一刻。
                        val dueAt =
                            call.argument<Number>("dueAt")?.toLong() ?: at ?: 0L
                        // 优先级和它的颜色：提醒页标题上方那条色条、通知图标的
                        // 染色都用它们。
                        val priority = call.argument<String>("priority") ?: "none"
                        val priorityColor = call.argument<String>("priorityColor") ?: ""
                        if (taskId != null && at != null) {
                            StrongAlarm.schedule(
                                applicationContext,
                                taskId,
                                at,
                                key ?: taskId,
                                title,
                                body,
                                dueAt,
                                priority,
                                priorityColor,
                            )
                        }
                        result.success(true)
                    }
                    "cancelStrong" -> {
                        val taskId = call.argument<String>("taskId")
                        val key = call.argument<String>("key") ?: taskId
                        if (taskId != null) {
                            StrongAlarm.cancel(applicationContext, taskId, key ?: taskId)
                        }
                        result.success(true)
                    }
                    "showStrongTest" -> {
                        val title = call.argument<String>("title") ?: "强提醒"
                        val body = call.argument<String>("body") ?: ""
                        StrongAlarm.showTest(applicationContext, title, body)
                        result.success(true)
                    }
                    "popStrongActions" -> {
                        // 锁屏提醒页上按的「完成 / 稍后」：交给 Dart 侧执行。
                        result.success(StrongActions.popActions(applicationContext))
                    }
                    "canOverlay" -> result.success(StrongAlarm.canDrawOverlays(applicationContext))
                    "requestOverlay" -> {
                        StrongAlarm.requestOverlay(this)
                        result.success(true)
                    }
                    "takeStrongTaskId" -> {
                        val id = pendingStrongTaskId
                        pendingStrongTaskId = null
                        result.success(id)
                    }
                    "leaveApp" -> {
                        // 让用户回到他刚才在用的东西，而不是停在我们的首页。
                        Handler(Looper.getMainLooper()).post {
                            moveTaskToBack(true)
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // 冷启动时先记下意图里带的强提醒任务。
        pendingStrongTaskId = intent?.getStringExtra(StrongAlarm.EXTRA_TASK_ID)
        super.onCreate(savedInstanceState)
        // 应用内更新下载的 APK 装完就没用了，启动时把旧版本清掉：
        // 不清的话每更新一版就多留一个 60MB 多的包，几十版下来几个 GB。
        ApkInstaller.cleanupOldApks(applicationContext, onlyOlderToInstalled = true)
        // 1.86.48 / 1.86.49 的锁屏卡片是通知做的，渠道还留在系统设置里。
        // 现在改成小组件了，那条渠道点了没反应，启动时清掉。
        LockCardNotifier.deleteLegacyChannel(applicationContext)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // 应用已在前台/后台时，闹钟再次拉起的路径。
        pendingStrongTaskId = intent.getStringExtra(StrongAlarm.EXTRA_TASK_ID)
    }

    override fun onDestroy() {
        stopVibration()
        // 识别器/录音器持有麦克风：页面没了就得放掉。（桥暂时没挂，这里仍是
        // 幂等的清理，将来放开 attach 也不用改。）
        SpeechBridge.detach()
        AudioBridge.detach()
        FileBridge.detach()
        QuickButtonService.dartRefresh = null
        QuickAddActivity.onSaved = null
        super.onDestroy()
    }

    /**
     * 选文件的结果，转给文件桥。
     *
     * 用 `startActivityForResult` 而不是 Activity Result API：这个类是
     * FlutterActivity，回调走 `onActivityResult` 最省事，也不用改基类。
     */
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (FileBridge.onActivityResult(requestCode, resultCode, data)) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    /**
     * 麦克风权限的结果，转给语音识别那一侧。
     *
     * 识别器是应用自己建的，权限弹窗的结果不会自己回到它那里，得在这里转一手。
     */
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        SpeechBridge.onPermissionResult(requestCode, grantResults)
        AudioBridge.onPermissionResult(requestCode, grantResults)
    }

    /**
     * 强震动：按用户在「外观」里选的「震动节奏」播。
     *
     * 节奏由 Dart 侧定义并传过来（见 `lib/data/strong_vibration.dart`），
     * 这里只负责照着播；传不到就用原生那份兜底常量（和 Dart 的默认档一致）。
     *
     * 应用内这一页和锁屏上那个独立引擎用的是**同一套**节奏，两边听起来
     * 才是一回事。
     */
    private fun vibrateStrong(arguments: Any?) {
        val steps = StrongVibration.stepsFrom(arguments)
        StrongVibration.start(this, if (steps.isEmpty()) null else steps)
    }

    /** 试听某一档节奏：播一遍就停（用户正在挑，想先听个响）。 */
    private fun previewVibration(arguments: Any?) {
        val steps = StrongVibration.stepsFrom(arguments)
        StrongVibration.preview(this, if (steps.isEmpty()) null else steps)
    }

    private fun stopVibration() {
        StrongVibration.stop(this)
    }
    /** 本应用的无障碍服务是否已经在系统里打开。 */
    private fun isAccessibilityOn(): Boolean = AppPermissions.accessibilityEnabled(this)

}
