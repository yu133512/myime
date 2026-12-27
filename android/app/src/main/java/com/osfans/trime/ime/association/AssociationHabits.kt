package com.osfans.trime.ime.association

/** What this person typed after a word, and how often. Not thread-safe. */
internal class AssociationHabits {
    class Use(val next: String, var count: Int, var last: Long)

    private val uses = HashMap<String, MutableList<Use>>()
    private var clock = 0L
    var size = 0
        private set

    /** Most used first, then most recent. */
    fun next(context: String): List<Use> =
        uses[context].orEmpty().sortedWith(compareByDescending(Use::count).thenByDescending(Use::last))

    fun record(context: String, next: String) {
        clock++
        val known = uses.getOrPut(context) { mutableListOf() }
        val use = known.find { it.next == next }
        if (use == null) {
            known += Use(next, 1, clock)
            size++
            if (size > LIMIT) trim()
            return
        }
        use.count++
        use.last = clock
        // Halving keeps old favourites from outweighing what is used now.
        if (use.count > MAX_COUNT) known.forEach { it.count = (it.count + 1) / 2 }
    }

    fun clear() {
        uses.clear()
        size = 0
    }

    private fun trim() {
        uses.flatMap { (context, known) -> known.map { context to it } }
            .sortedWith(compareBy({ it.second.count }, { it.second.last }))
            .take(size - LIMIT + LIMIT / 10)
            .forEach { (context, use) ->
                uses[context]?.let {
                    it.remove(use)
                    if (it.isEmpty()) uses.remove(context)
                }
                size--
            }
    }

    fun encode(): String = buildString {
        uses.flatMap { (context, known) -> known.map { context to it } }
            .sortedBy { it.second.last }
            .forEach { (context, use) -> append(context).append('\t').append(use.next).append('\t').append(use.count).append('\n') }
    }

    companion object {
        const val LIMIT = 5000
        const val MAX_COUNT = 30

        /** Lines are ordered oldest use first. Damaged lines are skipped. */
        fun decode(text: String) = AssociationHabits().apply {
            for (line in text.lineSequence()) {
                val fields = line.split('\t')
                val count = fields.getOrNull(2)?.toIntOrNull() ?: continue
                if (fields.size != 3 || fields[0].isEmpty() || fields[1].isEmpty() || count !in 1..MAX_COUNT) continue
                val known = uses.getOrPut(fields[0]) { mutableListOf() }
                if (known.any { it.next == fields[1] }) continue
                known += Use(fields[1], count, ++clock)
                size++
            }
            if (size > LIMIT) trim()
        }
    }
}
