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
 * ## 节奏由 Dart 侧给，这里只负责照着播
 *
 * 现在有四档节奏可选（渐强 / 心跳 / 急促 / 闹钟），用户在「外观」里选。
 * 节奏的**定义只有一份**——`lib/data/strong_vibration.dart`；原生这边收到
 * 什么就播什么，不自己再写一份。这样外观页里画出来的波形和真正响起来的
 * 震动永远是同一套，不会两处各写一份然后走偏。
 *
 * 传过来的是每段的 `timings` + `amplitudes` + 段间停顿（见 [Step]）。
 *
 * [DEFAULT_STEPS] 是**兜底**：用户还没在外观里选过时用这一份。它必须和 Dart
 * 侧 `StrongVibrationPatterns.escalating`（默认档「渐强」）完全一致——两边
 * 不一致的话，用户没选过和选过「渐强」会震出两种声音。
 *
 * ## 兼容性
 *
 *  * Android 8.0+ 用 `createWaveform(timings, amplitudes)`，振幅可控；
 *  * 更早的机型只有 `vibrate(pattern)`，振幅那一维给不了，退回同一串节奏；
 *  * 没有马达 / 用户关了震动：什么都不做，不报错。
 */
object StrongVibration {

    /**
     * 一段震动：疏密（timings）+ 力度（amplitudes）+ 这一段之后的停顿。
     *
     * Android 的 `createWaveform` 约定：`timings[0]` 是第一次震动前的延时，
     * 之后「震 / 停」交替；`amplitudes` 与 `timings` 等长，偶数位是停顿。
     */
    class Step(
        val timings: LongArray,
        val amplitudes: IntArray,
        val gapMillis: Long,
    )

    /**
     * 兜底节奏：和 Dart 侧默认档「渐强」一致。
     *
     * 轻（150）三个短脉冲 → 中（200 / 235）两下 → 强（255）一记长震。
     */
    private val DEFAULT_STEPS = listOf(
        // 1) 轻三连滴：70ms 一下，间隔 80ms，最后停 260ms。
        Step(
            timings = longArrayOf(0, 70, 80, 70, 80, 70),
            amplitudes = intArrayOf(0, 150, 0, 150, 0, 150),
            gapMillis = 260,
        ),
        // 2) 中频两下：220ms、120ms，最后停 240ms。
        Step(
            timings = longArrayOf(0, 220, 120, 120),
            amplitudes = intArrayOf(0, 200, 0, 235),
            gapMillis = 240,
        ),
        // 3) 低频长震：520ms 满幅，最后停 420ms。
        Step(
            timings = longArrayOf(0, 520),
            amplitudes = intArrayOf(0, 255),
            gapMillis = 420,
        ),
    )

    private val handler = Handler(Looper.getMainLooper())

    @Volatile
    private var running = false

    /** 循环播放（强提醒）还是只播一遍（试听）。 */
    private var loop = true

    /** 当前要播的几段。 */
    private var steps: List<Step> = DEFAULT_STEPS

    /** 播到第几段了（循环时用来取下一段）。 */
    private var index = 0

    /** 试听播完最后一段之后要停，得留住 context。 */
    private var appContext: Context? = null

    /**
     * 开始（或重新开始）震动循环。
     *
     * @param steps 要播的几段；传空就退回 [DEFAULT_STEPS]。
     * @param loop true = 一直循环（强提醒）；false = 播一遍就停（试听）。
     */
    fun start(
        context: Context,
        steps: List<Step>? = null,
        loop: Boolean = true,
    ) {
        stop(context)
        val vibrator = vibrator(context) ?: return
        if (!vibrator.hasVibrator()) return
        val list = if (steps.isNullOrEmpty()) DEFAULT_STEPS else steps
        this.steps = list
        this.loop = loop
        this.index = 0
        this.appContext = context.applicationContext
        running = true
        playNext(vibrator)
    }

    /** 试听：把几段按顺序播一遍就停（用户正在挑节奏，想听个响）。 */
    fun preview(context: Context, steps: List<Step>? = null) {
        start(context, steps, loop = false)
    }

    /** 停掉震动。清掉排队里的下一段，并立刻掐断正在响的那一段。 */
    fun stop(context: Context) {
        running = false
        handler.removeCallbacksAndMessages(null)
        runCatching { vibrator(context)?.cancel() }
    }

    private fun playNext(vibrator: Vibrator) {
        if (!running) return
        val list = steps
        if (list.isEmpty()) {
            running = false
            return
        }
        val step = list[index % list.size]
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
        handler.postDelayed({
            if (!loop && index >= list.size) {
                // 试听：最后一段播完就收工，别一直响下去。
                appContext?.let { stop(it) }
            } else {
                playNext(vibrator)
            }
        }, step.gapMillis)
    }

    /**
     * 从平台通道的参数里解析出节奏。
     *
     * 参数形状：`{'steps': [{'timings': [...], 'amplitudes': [...], 'gap': n}]}`。
     * 解析不出来就返回空列表，调用方退回 [DEFAULT_STEPS]。
     */
    fun stepsFrom(arguments: Any?): List<Step> {
        val map = arguments as? Map<*, *> ?: return emptyList()
        val raw = map["steps"] as? List<*> ?: return emptyList()
        val out = mutableListOf<Step>()
        for (item in raw) {
            val entry = item as? Map<*, *> ?: continue
            val timings = toLongArray(entry["timings"]) ?: continue
            val amplitudes = toIntArray(entry["amplitudes"]) ?: continue
            // 两个数组必须一样长，否则 createWaveform 会抛。
            if (timings.isEmpty() || timings.size != amplitudes.size) continue
            val gap = (entry["gap"] as? Number)?.toLong() ?: 0L
            out.add(Step(timings, amplitudes, gap))
        }
        return out
    }

    /** 通道传过来的数字列表可能是 `List<*>`、`IntArray` 或 `LongArray`，都收下。 */
    private fun toLongArray(value: Any?): LongArray? = when (value) {
        is LongArray -> value
        is IntArray -> LongArray(value.size) { value[it].toLong() }
        is List<*> -> {
            val out = LongArray(value.size)
            for (i in value.indices) {
                out[i] = (value[i] as? Number)?.toLong() ?: return null
            }
            out
        }
        else -> null
    }

    private fun toIntArray(value: Any?): IntArray? = when (value) {
        is IntArray -> value
        is LongArray -> IntArray(value.size) { value[it].toInt() }
        is List<*> -> {
            val out = IntArray(value.size)
            for (i in value.indices) {
                out[i] = (value[i] as? Number)?.toInt() ?: return null
            }
            out
        }
        else -> null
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
