package app.remindsync.remindsync

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/**
 * 强提醒的震动节奏。
 *
 * ## 为什么不用一条固定的长波形
 *
 * 以前只有一段 `0,1200,400,900,400,1200,800`：1200ms 的长震 × 3，中间只隔
 * 400ms。那是**一种频率**（大约 1.5Hz 的低频嗡鸣），而且从头到尾力度一样。
 * 睡着的人对这种「一直嗡」的反应很弱——耳朵在低频连续刺激下会迅速适应，
 * 于是那一版强提醒常常「响了但没醒」。
 *
 * 现在换成**三段不同频率**轮流上：
 *
 *  1. **高频三连滴**（70ms 一下，间隔 80ms）——密集的短脉冲，靠「滴答」的节奏
 *     抓住注意力，和长震完全是两种刺激；
 *  2. **中频两下**（220ms / 120ms）——过渡，把人从浅睡往深唤醒推；
 *  3. **低频长震**（520ms，最强）——一记重锤，给出「该起来了」的信号。
 *
 * 三段循环播放，直到用户处理掉这一页（`stop`）。**力度也是起伏的**：每一段
 * 都有自己的振幅序列（Android 8+ 生效），低频那记直接给满幅 255。
 *
 * 「不同频率」这件事在物理上是两件事：脉冲的疏密（频率）和振幅（强度）。
 * 这一版两样都做了，所以比原来那声「一直嗡」更容易把人叫醒。
 *
 * ## 兼容性
 *
 *  * Android 8.0+ 用 `createWaveform(timings, amplitudes)`，振幅可控；
 *  * 更早的机型只有 `vibrate(pattern)`，振幅那一维给不了，退回同一串节奏；
 *  * 没有马达 / 用户关了震动：什么都不做，不报错。
 */
object StrongVibration {

    /** 一段震动：疏密（timings）+ 力度（amplitudes）+ 这一段之后的停顿。 */
    private class Step(
        val timings: LongArray,
        val amplitudes: IntArray,
        val gapMillis: Long,
    )

    /** 三段不同频率，按顺序循环。 */
    private val STEPS = listOf(
        // 1) 高频三连滴：70ms 一下，间隔 80ms，最后停 260ms。
        Step(
            timings = longArrayOf(0, 70, 80, 70, 80, 70),
            amplitudes = intArrayOf(0, 255, 0, 255, 0, 255),
            gapMillis = 260,
        ),
        // 2) 中频两下：220ms、120ms，最后停 240ms。
        Step(
            timings = longArrayOf(0, 220, 120, 120),
            amplitudes = intArrayOf(0, 190, 0, 235),
            gapMillis = 240,
        ),
        // 3) 低频长震：520ms 满幅，最后停 420ms（这一段最长，给一点喘息）。
        Step(
            timings = longArrayOf(0, 520),
            amplitudes = intArrayOf(0, 255),
            gapMillis = 420,
        ),
    )

    private val handler = Handler(Looper.getMainLooper())

    @Volatile
    private var running = false

    private var index = 0

    /** 开始（或重新开始）震动循环。 */
    fun start(context: Context) {
        stop(context)
        val vibrator = vibrator(context) ?: return
        if (!vibrator.hasVibrator()) return
        running = true
        index = 0
        playNext(vibrator)
    }

    /** 停掉震动。清掉排队里的下一段，并立刻掐断正在响的那一段。 */
    fun stop(context: Context) {
        running = false
        handler.removeCallbacksAndMessages(null)
        runCatching { vibrator(context)?.cancel() }
    }

    private fun playNext(vibrator: Vibrator) {
        if (!running) return
        val step = STEPS[index % STEPS.size]
        index += 1
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                // repeat = -1：只播一次。循环由这里自己排，下一段接得上。
                vibrator.vibrate(
                    VibrationEffect.createWaveform(step.timings, step.amplitudes, -1),
                )
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(step.timings, -1)
            }
        } catch (_: Exception) {
            // 个别 ROM 上马达被别的应用占着时会抛：安静失败，别把应用带走。
            return
        }
        handler.postDelayed({ playNext(vibrator) }, step.gapMillis)
    }

    private fun vibrator(context: Context): Vibrator? {
        val ctx = context.applicationContext
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            ctx.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }
}
