package app.remindsync.remindsync

import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

/**
 * 让锁屏卡片「自己出现 / 自己收起」的那个后台服务。
 *
 * ## 它解决什么
 *
 * 卡片是一个盖在锁屏上的页面（[LockCardActivity]）。页面本身不会知道「用户
 * 又锁屏了」——Android 的 `ACTION_SCREEN_ON` / `ACTION_USER_PRESENT` 只发给
 * **运行中注册的**接收器，manifest 里注册收不到。所以必须有个东西一直活着替
 * 我们听这两个广播，那就是这个前台服务。
 *
 * ## 代价（说清楚）
 *
 * 前台服务从 Android 8 起**必须**带一条通知，这是系统强制的、去不掉。所以用户
 * 会在通知栏看到一条「锁屏待办 · 正在盯着锁屏」——它不是那张卡片，只是系统
 * 对「这个应用有个常驻服务」的标识。渠道重要度压到最低、不响不震不显示角标。
 *
 * ## 什么时候跑
 *
 *  * 有任务要盯、且开关开着：启动；
 *  * 开关关掉 / 任务清空：停掉（[LockCardNotifier.sync] 里判断）。
 *
 * 停了之后锁屏上就不会再出现卡片，也不会留那条通知。
 */
class LockCardService : Service() {

    companion object {
        private const val CHANNEL_ID = "lock_card_service"
        private const val NOTIFICATION_ID = 20260902
        private const val ACTION_REFRESH = "app.remindsync.lockcard.SERVICE_REFRESH"

        /** 启动（已经在跑就只是让它重算一次）。 */
        fun start(context: Context) {
            val intent = Intent(context, LockCardService::class.java)
                .setAction(ACTION_REFRESH)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Exception) {
                // Android 12+ 从后台起前台服务要豁免条件（悬浮窗权限是其中之一）。
                // 起不来就退回到页面的入口：下次应用在前台时会再试。
            }
        }

        /** 停掉：锁屏上将不再出现卡片。 */
        fun stop(context: Context) {
            runCatching { context.stopService(Intent(context, LockCardService::class.java)) }
        }

        /** 内容变了：让页面对一下当前该显示什么。 */
        fun refresh(context: Context) {
            context.startService(
                Intent(context, LockCardService::class.java).setAction(ACTION_REFRESH),
            )
        }
    }

    /** 亮屏 / 灭屏 / 解锁：三个时刻决定了卡片的出场和退场。 */
    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_ON -> {
                    // 亮屏且还锁着：把当前窗口里的清单挂上去。
                    //
                    // 以前这里只在「有新安排」时弹一次，用户开了权限、锁屏上
                    // 却什么都没看到。现在只要窗口里有内容就显示；解锁 / 灭屏
                    // 时再收起。位置和底色可以在设置里单独调。
                    val rows = LockCardNotifier.rowsOf(
                        this@LockCardService,
                        System.currentTimeMillis(),
                    )
                    if (isLocked() && rows.isNotEmpty()) {
                        LockCardActivity.launch(this@LockCardService)
                    }
                }
                Intent.ACTION_USER_PRESENT -> {
                    // 解锁了：卡片必须让开，否则会盖在桌面上。
                    LockCardActivity.dismiss(this@LockCardService)
                }
                Intent.ACTION_SCREEN_OFF -> {
                    // 灭屏：先收起，下次亮屏再按需弹。
                    LockCardActivity.dismiss(this@LockCardService)
                }
            }
        }
    }

    private var registered = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        startForeground(NOTIFICATION_ID, buildNotification())
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        // Android 14 要求显式声明「不是导出组件」的接收器。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(screenReceiver, filter)
        }
        registered = true
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // 刚改了设置、刚有新安排进窗口：如果此刻正锁着且屏幕亮着，就把
        // 当前清单放出来。没有内容时页面自己会退出，不闪一张空卡。
        if (isInteractive() && isLocked() &&
            LockCardNotifier.rowsOf(this, System.currentTimeMillis()).isNotEmpty()
        ) {
            LockCardActivity.launch(this)
        }
        return START_STICKY
    }

    override fun onDestroy() {
        if (registered) {
            runCatching { unregisterReceiver(screenReceiver) }
            registered = false
        }
        super.onDestroy()
    }

    private fun isLocked(): Boolean {
        val keyguard = getSystemService(KeyguardManager::class.java) ?: return false
        // isDeviceLocked：有锁屏密码且确实锁着。比 isKeyguardLocked 更准——
        // 后者在「锁屏但未设密码」时也可能为 true。
        return keyguard.isDeviceLocked || keyguard.isKeyguardLocked
    }

    /** 屏幕亮着吗。
     *
     * 灭屏时不能弹：那样会在用户没看的时候拉起一个页面，既没用又可能被系统
     * 拦下来。留着「待提示」，下次亮屏再弹。
     */
    private fun isInteractive(): Boolean {
        val power = getSystemService(android.os.PowerManager::class.java) ?: return false
        return power.isInteractive
    }

    private fun buildNotification(): Notification {
        ensureChannel()
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setContentTitle("锁屏待办")
            .setContentText("正在盯着锁屏，有安排时会显示在上面")
            .setContentIntent(open)
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            // 锁屏上不要再出现一条通知——卡片是我们自己画的页面。
            // 这一条只在通知栏里当「服务在跑」的标识。
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .build()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "锁屏待办服务",
            NotificationManager.IMPORTANCE_MIN,
        ).apply {
            description = "让锁屏上的待办卡片能跟着锁屏显示和收起"
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
            lockscreenVisibility = NotificationCompat.VISIBILITY_SECRET
        }
        manager.createNotificationChannel(channel)
    }
}
