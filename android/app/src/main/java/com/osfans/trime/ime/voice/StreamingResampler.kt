package com.osfans.trime.ime.voice

/** Linear interpolation, with the fractional sample position carried across buffers. */
internal class StreamingResampler(private val inputRate: Int) {
    private var index = 0L
    private var next = 0L
    private var previous = 0f

    fun convert(input: ShortArray, count: Int): FloatArray {
        val output = FloatArray((count.toLong() * OUTPUT_RATE / inputRate).toInt() + 2)
        var used = 0
        for (i in 0 until count) {
            val current = input[i] / 32768f
            val position = index * OUTPUT_RATE
            while (next <= position) {
                val fraction = (position - next).toFloat() / OUTPUT_RATE
                output[used++] = current + (previous - current) * fraction
                next += inputRate
            }
            previous = current
            index++
        }
        return output.copyOf(used)
    }

    companion object {
        const val OUTPUT_RATE = 16_000
    }
}
