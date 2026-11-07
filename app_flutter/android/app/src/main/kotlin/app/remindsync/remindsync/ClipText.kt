package app.remindsync.remindsync

import java.util.concurrent.TimeUnit

/**
 * 把「刚复制/刚选中」的一段文字拆成任务候选。
 *
 * 复制来的文本经常是多行的（微信聊天、网页段落）。规则：
 *  · 第一行当标题：去掉开头的序号/项目符号/表情；超过 30 字先在第一个句读处
 *    截断，再不行硬截 30 字加省略号；
 *  · 其余行当备注；
 *  · 文字里有时间/日期就交给现有的 [QuickParse] 抽走，标题里不再留时间；
 *  · 多行且每行都像一条独立任务时，每行各生成一条候选。
 *
 * 解析失败不会返回 null：没有时间也会给一个一小时后的默认提醒，悬浮卡里能改。
 */
object ClipText {

    /** 一条候选：标题、备注、提醒时刻。 */
    data class Candidate(val title: String, val note: String, val at: Long)

    private val bulletPrefix =
        Regex("^\\s*(?:[\\(（]?\\d{1,2}[\\.\\、\\)）)]|[①-⑳]|[-*•·])\\s*")
    private val sentenceBreak = Regex("[。，,！!？?；;]")

    /**
     * @param now 当前时间，默认取系统时钟；测试/调试时可注入。
     */
    fun candidates(raw: String, now: Long = System.currentTimeMillis()): List<Candidate> {
        val rawLines = raw.replace("\r\n", "\n").replace("\r", "\n").split("\n")
        val lines = rawLines.mapNotNull { rawLine ->
            val text = stripLeadingNoise(rawLine)
            if (text.isEmpty()) null else Line(text, hasListMarker(rawLine))
        }
        if (lines.isEmpty()) return emptyList()

        // 多行文本有两种：第一行标题 + 后面备注，或者每行都是一条独立任务。
        // 后者要求每行都带序号/项目符号，或每行自己带一个可识别的时间。
        val looksMulti = lines.size >= 2 &&
            lines.all { it.marked || QuickParse.parse(it.text) != null }

        if (looksMulti) {
            return lines.mapNotNull { line ->
                val parsed = QuickParse.parse(line.text)
                val title = shortenTitle(if (parsed == null) line.text else parsed.title)
                if (title.isEmpty()) null
                else Candidate(title, "", parsed?.at ?: defaultDue(now))
            }
        }

        val first = lines.first().text
        // 时间可能写在第二行（例如「买牛奶\n明天 10 点」）：整段再试一次。
        val whole =
            if (lines.size > 1) QuickParse.parse(lines.joinToString(" ") { it.text }) else null
        val firstParsed = QuickParse.parse(first)
        val at = firstParsed?.at ?: whole?.at ?: defaultDue(now)
        val title = shortenTitle(
            if (firstParsed == null) first else firstParsed.title.ifBlank { first },
        )
        val note = if (lines.size > 1) {
            lines.drop(1).joinToString("\n") { it.text }
        } else {
            ""
        }
        return listOf(Candidate(title, note, at))
    }

    private data class Line(val text: String, val marked: Boolean)

    private fun hasListMarker(rawLine: String): Boolean = bulletPrefix.containsMatchIn(rawLine)

    /** 去掉一行开头的序号（`1.` / `1、` / `(2)` / `①`）、项目符号和表情。 */
    fun stripLeadingNoise(line: String): String {
        var text = line.trim().replaceFirst(bulletPrefix, "")
        var index = 0
        while (index < text.length) {
            val cp = Character.codePointAt(text, index)
            if (isLeadingEmoji(cp) || cp == 0x20 || cp == 0x3000) {
                index += Character.charCount(cp)
            } else {
                break
            }
        }
        return text.substring(index).trim()
    }

    /** 标题超过 30 字：先按句读截断，截不动再硬截 30 字加省略号。 */
    fun shortenTitle(raw: String): String {
        val title = raw.trim()
        if (title.length <= 30) return title
        val match = sentenceBreak.find(title)
        if (match != null && match.range.first > 0) {
            val head = title.substring(0, match.range.first).trim()
            if (head.isNotEmpty() && head.length <= 30) {
                return head
            }
        }
        var end = minOf(30, title.length)
        // 别把 emoji 的代理对从中间劈开。
        if (end > 0 && Character.isHighSurrogate(title[end - 1])) end -= 1
        return title.substring(0, end) + "…"
    }

    private fun isLeadingEmoji(cp: Int): Boolean =
        cp in 0x1F000..0x1FAFF ||
            cp in 0x2600..0x27BF ||
            cp in 0xFE00..0xFE0F ||
            cp == 0x200D

    private fun defaultDue(now: Long): Long = now + TimeUnit.HOURS.toMillis(1)
}

/** 同一段文字 5 秒内不重复弹卡。 */
class ClipTextDeduper {
    private var lastText: String? = null
    private var lastAt: Long = 0L

    fun accept(text: String, now: Long, windowMs: Long = 5_000L): Boolean {
        val normalized = text.trim()
        if (normalized.isEmpty()) return false
        if (normalized == lastText && now - lastAt < windowMs) return false
        lastText = normalized
        lastAt = now
        return true
    }
}
