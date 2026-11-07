package app.remindsync.remindsync

import java.util.Calendar

/** 悬浮窗要展示的一条任务：标题 + 提醒时刻（+ 可选备注）。 */
data class QuickTask(val title: String, val at: Long, val note: String = "")

/**
 * 从一段文字里粗略判断「这像不像一条带时间的任务」。
 *
 * 只认最常见的几种写法，宁可漏判也不乱弹：
 *  · 时间：9:30 / 9点 / 9点半 / 下午3点 / 晚上八点 / 明天 / 今天 / 后天 / 周三；
 *  · 标题：去掉时间词之后剩下的部分，空的话退回原文。
 */
object QuickParse {

    private val clock = Regex("(\\d{1,2})[:：](\\d{2})")
    private val hourOnly = Regex("(上午|中午|下午|傍晚|晚上|凌晨)?\\s*(\\d{1,2}|[一二三四五六七八九十]{1,3})\\s*[点時时](半|\\d{1,2}分?)?")
    private val dayWord = Regex("(今天|今晚|明天|明早|明晚|后天|大后天|下周[一二三四五六日天]|周[一二三四五六日天]|星期[一二三四五六日天])")
    private val nextMonthDay = Regex("下个?月\\s*(\\d{1,2})\\s*[日号]")
    private val weekend = Regex("(周|星期)(末|六|天)")

    private val monthDay = Regex("(\\d{1,2})月(\\d{1,2})[日号]")

    private val chinese = mapOf(
        '一' to 1, '二' to 2, '三' to 3, '四' to 4, '五' to 5,
        '六' to 6, '七' to 7, '八' to 8, '九' to 9, '十' to 10,
    )


    // 英文写法：tomorrow 9am / today at 18:00 / 9:30pm。
    private val enDay = Regex("(?i)\\b(today|tonight|tomorrow|tmrw)\\b")
    private val enClock = Regex("(?i)\\b(\\d{1,2})(?::(\\d{2}))?\\s*(am|pm)\\b")
    private val enAt = Regex("(?i)\\bat\\s+(\\d{1,2})(?::(\\d{2}))?\\b")

    private val afterMinutes = Regex("(\\d{1,3})\\s*分钟后")
    private val afterHours = Regex("(\\d{1,2}|[一二三四五六七八九十]{1,2})\\s*(小时|个?钟头)后")

    /** 解析失败（没有时间、或者标题太短）就返回 null。 */
    fun parse(text: String): QuickTask? {
        val raw = text.replace("\n", " ").trim()
        if (raw.length < 4) return null

        // 「20 分钟后」「两小时后」：相对时间优先，命中就直接算。
        afterMinutes.find(raw)?.let { m ->
            val minutes = m.groupValues[1].toIntOrNull()
            if (minutes != null && minutes in 1..720) {
                val at = System.currentTimeMillis() + minutes * 60_000L
                val title = cleanTitleRelative(raw, m.value)
                if (title.length >= 2) return QuickTask(title, at)
            }
        }
        afterHours.find(raw)?.let { m ->
            val value = m.groupValues[1]
            val hours = value.toIntOrNull()
                ?: chineseValue(value.toCharArray())
            if (hours != null && hours in 1..48) {
                val at = System.currentTimeMillis() + hours * 3_600_000L
                val title = cleanTitleRelative(raw, m.value)
                if (title.length >= 2) return QuickTask(title, at)
            }
        }

        val calendar = Calendar.getInstance()
        var hour = -1
        var minute = 0
        var matched = false

        clock.find(raw)?.let { m ->
            hour = m.groupValues[1].toIntOrNull() ?: -1
            minute = m.groupValues[2].toIntOrNull() ?: 0
            matched = hour in 0..23
        }

        if (!matched) {
            hourOnly.find(raw)?.let { m ->
                val prefix = m.groupValues[1]
                val value = m.groupValues[2]
                val n = value.toIntOrNull() ?: value.toCharArray().let { chars ->
                    chineseValue(chars)
                }
                if (n != null && n in 0..23) {
                    hour = n
                    val tail = m.groupValues[3]
                    minute = when {
                        tail == "半" -> 30
                        tail.endsWith("分") -> tail.dropLast(1).toIntOrNull() ?: 0
                        tail.isNotEmpty() -> tail.toIntOrNull() ?: 0
                        else -> 0
                    }
                    if (prefix == "下午" || prefix == "傍晚" || prefix == "晚上") {
                        if (hour in 1..11) hour += 12
                    }
                    if (prefix == "中午" && hour in 1..10) hour += 12
                    if (prefix == "凌晨" && hour == 12) hour = 0
                    matched = true
                }
            }
        }

        if (!matched) {
            // 没有钟点、但有日期（明天 / 下周一 / 11月8日）：按当天 9:00 的全天任务。
            val hasDate = dayWord.containsMatchIn(raw) ||
                monthDay.containsMatchIn(raw) ||
                nextMonthDay.containsMatchIn(raw) ||
                weekend.containsMatchIn(raw)
            if (hasDate) {
                hour = 9
                minute = 0
                matched = true
            }
        }

        if (!matched) {
            // 中文没命中，试一次英文写法。
            parseEnglish(raw)?.let { return it }
            return null
        }

        // 哪一天：今天 / 明天 / 后天 / 周几 / 某月某日；都没写就是今天。
        var dayOffset = 0
        dayWord.find(raw)?.let { m ->
            val word = m.value
            dayOffset = when {
                word.startsWith("今天") || word.startsWith("今晚") -> 0
                word.startsWith("明天") || word.startsWith("明早") || word.startsWith("明晚") -> 1
                word == "后天" -> 2
                word == "大后天" -> 3
                word.contains("周") || word.contains("星期") -> {
                    val target = weekdayOf(word.last())
                    if (target == null) 0 else {
                        val today = calendar.get(Calendar.DAY_OF_WEEK)
                        var diff = target - today
                        if (diff <= 0) diff += 7
                        diff
                    }
                }
                else -> 0
            }
        }

        // 「下个月 5 号」：先算月份再算天。
        nextMonthDay.find(raw)?.let { m ->
            val day = m.groupValues[1].toIntOrNull()
            if (day != null && day in 1..31) {
                val target = Calendar.getInstance().apply {
                    set(Calendar.DAY_OF_MONTH, 1)
                    add(Calendar.MONTH, 1)
                    set(Calendar.DAY_OF_MONTH, day)
                    set(Calendar.HOUR_OF_DAY, 0)
                    set(Calendar.MINUTE, 0)
                    set(Calendar.SECOND, 0)
                }
                val days = ((target.timeInMillis - startOfToday()) / 86_400_000L).toInt()
                if (days >= 0) dayOffset = days
            }
        }

        // 「周末」按最近的周六算。
        weekend.find(raw)?.let {
            val today = calendar.get(Calendar.DAY_OF_WEEK)
            var diff = Calendar.SATURDAY - today
            if (diff < 0) diff += 7
            if (dayOffset == 0 && !dayWord.containsMatchIn(raw)) dayOffset = diff
        }

        monthDay.find(raw)?.let { m ->
            val month = m.groupValues[1].toIntOrNull()
            val day = m.groupValues[2].toIntOrNull()
            if (month != null && day != null && month in 1..12 && day in 1..31) {
                val now = Calendar.getInstance()
                val target = Calendar.getInstance().apply {
                    set(Calendar.HOUR_OF_DAY, 0)
                    set(Calendar.MINUTE, 0)
                    set(Calendar.SECOND, 0)
                }
                var year = now.get(Calendar.YEAR)
                // 已经过去的月日算明年。
                if (month < now.get(Calendar.MONTH) + 1) year += 1
                target.set(year, month - 1, day)
                val days = ((target.timeInMillis - startOfToday()) / 86_400_000L).toInt()
                if (days >= 0) dayOffset = days
            }
        }

        calendar.add(Calendar.DAY_OF_YEAR, dayOffset)
        calendar.set(Calendar.HOUR_OF_DAY, hour)
        calendar.set(Calendar.MINUTE, minute)
        calendar.set(Calendar.SECOND, 0)
        calendar.set(Calendar.MILLISECOND, 0)

        var at = calendar.timeInMillis
        // 时间已经过了（今天 9 点但现在是 15 点）→ 顺延到明天。
        if (at < System.currentTimeMillis() - 60_000 && dayOffset == 0) {
            at += 86_400_000L
        }

        val title = cleanTitle(raw)
        if (title.length < 2) return null
        return QuickTask(title, at)
    }

    private fun chineseValue(chars: CharArray): Int? {
        if (chars.isEmpty()) return null
        if (chars.size == 1) return chinese[chars[0]]
        // 十一 / 十二 / 二十
        val first = chinese[chars[0]] ?: return null
        val second = chinese[chars.last()] ?: return null
        return when {
            chars[0] == '十' -> 10 + second
            chars.size == 2 && chars[1] == '十' -> first * 10
            chars.size == 3 -> first * 10 + second
            else -> null
        }
    }

    private fun weekdayOf(ch: Char): Int? = when (ch) {
        '一' -> Calendar.MONDAY
        '二' -> Calendar.TUESDAY
        '三' -> Calendar.WEDNESDAY
        '四' -> Calendar.THURSDAY
        '五' -> Calendar.FRIDAY
        '六' -> Calendar.SATURDAY
        '日', '天' -> Calendar.SUNDAY
        else -> null
    }

    private fun startOfToday(): Long = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, 0)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    /** 相对时间（「20 分钟后」）的标题清理。 */
    /** 英文：today / tomorrow + 9am / at 18:00。解析不出来返回 null。 */
    private fun parseEnglish(raw: String): QuickTask? {
        var hour = -1
        var minute = 0

        enClock.find(raw)?.let { m ->
            var h = m.groupValues[1].toIntOrNull() ?: return@let
            minute = m.groupValues[2].toIntOrNull() ?: 0
            val meridiem = m.groupValues[3].lowercase()
            if (meridiem == "pm" && h in 1..11) h += 12
            if (meridiem == "am" && h == 12) h = 0
            hour = h
        }
        if (hour < 0) {
            enAt.find(raw)?.let { m ->
                hour = m.groupValues[1].toIntOrNull() ?: -1
                minute = m.groupValues[2].toIntOrNull() ?: 0
            }
        }
        if (hour !in 0..23) return null

        val dayOffset = when (enDay.find(raw)?.value?.lowercase()) {
            "tomorrow", "tmrw" -> 1
            else -> 0
        }

        val calendar = Calendar.getInstance()
        calendar.add(Calendar.DAY_OF_YEAR, dayOffset)
        calendar.set(Calendar.HOUR_OF_DAY, hour)
        calendar.set(Calendar.MINUTE, minute)
        calendar.set(Calendar.SECOND, 0)
        calendar.set(Calendar.MILLISECOND, 0)
        var at = calendar.timeInMillis
        if (at < System.currentTimeMillis() - 60_000 && dayOffset == 0) {
            at += 86_400_000L
        }

        var title = raw
        for (regex in listOf(enClock, enAt, enDay)) {
            title = regex.replace(title, " ")
        }
        title = title.replace(Regex("\\s+"), " ").trim()
        title = title.trim(',', '.', ';', ':')
        if (title.length < 2) title = raw
        return QuickTask(title, at)
    }

    private fun cleanTitleRelative(raw: String, matched: String): String {
        var text = raw.replace(matched, " ")
        text = text.replace(Regex("\\s+"), " ").trim()
        text = text.trim('，', '。', ',', '.', '、', '：', ':')
        return if (text.length >= 2) text else raw
    }

    /** 去掉时间词，剩下的当标题；去完太短就用原文。 */
    private fun cleanTitle(raw: String): String {
        var text = raw
        for (regex in listOf(clock, hourOnly, dayWord, monthDay, nextMonthDay, weekend)) {
            text = regex.replace(text, " ")
        }
        text = text.replace(Regex("\\s+"), " ").trim()
        text = text.trim('，', '。', ',', '.', '、', '：', ':')
        return if (text.length >= 2) text else raw
    }
}
