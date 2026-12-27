package com.osfans.trime.data.db

/** Regular expressions typed by the user, one per line. Lines that are not valid are left out. */
internal class ClipboardRules(private val source: () -> String) {
    private var text: String? = null
    private var rules = emptyList<Regex>()

    private fun current(): List<Regex> {
        val latest = source()
        if (latest != text) {
            text = latest
            rules = lines(latest).mapNotNull { (_, line) -> compile(line) }
        }
        return rules
    }

    fun matches(value: String): Boolean = current().any { it.matches(value) }

    /** True when only the parts covered by the rules differ from the [previous] text. */
    fun sameContent(value: String, previous: String?): Boolean {
        val rules = current()
        if (rules.isEmpty() || previous == null || value == previous) return false
        fun strip(text: String) = rules.fold(text) { rest, rule -> rule.replace(rest, "") }
        return strip(value) == strip(previous)
    }

    companion object {
        /** The number of the first line that is not a regular expression, starting at 1. */
        fun invalidLine(text: String): Int? = lines(text).firstOrNull { (_, line) -> compile(line) == null }?.first

        private fun lines(text: String) =
            text.lines().mapIndexed { index, line -> index + 1 to line }.filter { it.second.isNotBlank() }

        private fun compile(line: String): Regex? = try {
            Regex(line)
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}
