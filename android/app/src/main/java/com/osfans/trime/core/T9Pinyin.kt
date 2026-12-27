/* SPDX-License-Identifier: GPL-3.0-or-later */
package com.osfans.trime.core

internal object T9Pinyin {
    private val groups = listOf("abc", "def", "ghi", "jkl", "mno", "pqrs", "tuv", "wxyz")
    private val syllables = T9Syllables.values.groupBy(::encode)
    private val longest = syllables.keys.maxOf(String::length)
    private val lockedPrefix = Regex("^(?:[a-z]+')*")
    private val digitRun = Regex("[2-9]+")
    private val commentSyllables = Regex("[a-züvāáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜńňǹḿ]+")

    fun encode(pinyin: String): String = pinyin.map { letter ->
        val group = groups.indexOfFirst { letter in it }
        if (group < 0) letter else '2' + group
    }.joinToString("")

    private fun prefix(raw: String) = lockedPrefix.find(raw)?.value.orEmpty()

    fun hasLocks(raw: String) = prefix(raw).isNotEmpty()

    fun choices(raw: String): List<String> {
        val digits = raw.removePrefix(prefix(raw)).takeWhile { it in '2'..'9' }
        return (minOf(digits.length, longest) downTo 1).flatMap { syllables[digits.take(it)].orEmpty() }
    }

    fun lock(raw: String, pinyin: String): String? {
        if (pinyin !in choices(raw)) return null
        val prefix = prefix(raw)
        // A user-entered separator can be consumed along with the selected syllable.
        return prefix + pinyin + "'" + raw.drop(prefix.length + pinyin.length).removePrefix("'")
    }

    fun delete(raw: String): String {
        val prefix = prefix(raw)
        if (prefix.isEmpty()) return raw.dropLast(1)
        val last = prefix.trimEnd('\'').substringAfterLast('\'')
        val start = prefix.lastIndexOf(last)
        return raw.take(start) + encode(last) + raw.drop(prefix.length)
    }

    /** Substitution preserves offsets in Rime's preedit, including its existing separators. */
    fun display(preedit: String, comment: String = ""): String {
        val hints = commentSyllables.findAll(comment.lowercase()).map {
            java.text.Normalizer.normalize(it.value, java.text.Normalizer.Form.NFD)
                .replace("u\u0308", "v").replace(Regex("\\p{M}"), "")
        }.toList()
        var hint = 0
        var cursor = 0
        return buildString {
            for (run in digitRun.findAll(preedit)) {
                val before = preedit.substring(cursor, run.range.first)
                append(before.replace('1', '\''))
                val letters = before.filter { it in 'a'..'z' }
                while (hint < hints.size && letters.contains(hints[hint])) hint++
                var offset = 0
                while (hint < hints.size && run.value.startsWith(encode(hints[hint]), offset)) {
                    val syllable = hints[hint++]
                    append(syllable)
                    offset += syllable.length
                }
                append(fallback(run.value.drop(offset)))
                cursor = run.range.last + 1
            }
            append(preedit.substring(cursor).replace('1', '\''))
        }
    }

    private fun fallback(digits: String): String = buildString {
        var offset = 0
        while (offset < digits.length) {
            val choice = (minOf(digits.length - offset, longest) downTo 1).firstNotNullOfOrNull { length ->
                syllables[digits.substring(offset, offset + length)]?.firstOrNull()
            } ?: groups[digits[offset] - '2'].first().toString()
            append(choice)
            offset += choice.length
        }
    }
}
