package com.osfans.trime.ime.voice

internal class SpaceVoiceGesture(private val slop: Int) {
    private enum class State { Idle, Pending, Moved, Held }
    private var state = State.Idle
    private var x = 0f
    private var y = 0f

    fun down(x: Float, y: Float) {
        this.x = x
        this.y = y
        state = State.Pending
    }

    fun move(x: Float, y: Float) {
        val dx = x - this.x
        val dy = y - this.y
        if (state == State.Pending && dx * dx + dy * dy > slop * slop) state = State.Moved
    }

    fun timeout(start: () -> Boolean) {
        if (state == State.Pending && start()) state = State.Held
    }

    fun end(): Boolean = (state == State.Held).also { state = State.Idle }

    companion object {
        const val HOLD_MS = 350L
    }
}
