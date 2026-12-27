package com.osfans.trime.ime.association

/** Read-only view of `association.txt`: lines of `context<TAB>next next` sorted by UTF-8 bytes. */
internal class AssociationTable(private val data: ByteArray) {
    operator fun contains(context: String): Boolean = find(context) >= 0

    fun next(context: String): List<String> {
        val start = find(context)
        if (start < 0) return emptyList()
        var end = start
        while (end < data.size && data[end] != NEWLINE) end++
        return data.decodeToString(start, end).split(' ')
    }

    /** Offset just after the tab of the matching line, or -1. */
    private fun find(context: String): Int {
        if (context.isEmpty()) return -1
        val key = context.encodeToByteArray()
        var low = 0
        var high = data.size
        while (low < high) {
            var start = (low + high) ushr 1
            while (start > low && data[start - 1] != NEWLINE) start--
            var index = 0
            while (index < key.size && start + index < data.size && data[start + index] == key[index]) index++
            val byte = if (start + index < data.size) data[start + index] else NEWLINE
            when {
                index == key.size && byte == TAB -> return start + index + 1
                index < key.size && (byte.toInt() and 0xFF) < (key[index].toInt() and 0xFF) -> {
                    low = start + index
                    while (low < high && data[low] != NEWLINE) low++
                    low++
                }
                else -> high = start
            }
        }
        return -1
    }

    private companion object {
        const val NEWLINE = '\n'.code.toByte()
        const val TAB = '\t'.code.toByte()
    }
}
