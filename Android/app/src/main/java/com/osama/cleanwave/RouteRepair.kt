package com.osama.cleanwave

/** Output changes and short stalls are recoverable without lowering audio quality. */
internal class RouteRepair {
    private var quietUntil = 0L
    private var nextRepair = 0L
    fun routeChanged(now: Long) { quietUntil = now + 45_000 }
    fun canAdvise(now: Long) = now >= quietUntil
    private var lastHead: Long? = null
    private var stalled = 0
    private var dry = false
    fun resetProgress() {
        lastHead = null
        stalled = 0
        dry = false
    }
    fun tryRepair(now: Long, flowing: Boolean, head: Long?, underrun: Boolean): Boolean {
        if (!flowing || head == null || head != lastHead) {
            resetProgress()
            lastHead = if (flowing) head else null
            dry = flowing && underrun
            return false
        }
        dry = dry || underrun
        stalled++
        if (!dry || stalled < 2 || now < nextRepair) return false
        resetProgress()
        nextRepair = now + 60_000
        routeChanged(now)
        return true
    }
}

/** Rebuilds that need no stalled output. Each has its own limit, so sound is never rebuilt over and over. */
internal class OutputRepair {
    private var shortTries = 0
    private var nextShort = 0L
    private var goodSince = -1L
    private var nextLastResort = 0L

    /** Android gave the output too little room, which only a new output can change. */
    fun tryShort(now: Long, short: Boolean): Boolean {
        if (!short) {
            if (goodSince < 0) goodSince = now
            if (now - goodSince >= 60_000) shortTries = 0
            return false
        }
        goodSince = -1
        if (now < nextShort && shortTries > 0) return false
        nextShort = now + waits[shortTries.coerceAtMost(waits.lastIndex)]
        shortTries++
        return true
    }

    /** Smart mode has nothing left to try. One fresh start, then a long rest. */
    fun tryLastResort(now: Long, exhausted: Boolean): Boolean {
        if (!exhausted || now < nextLastResort) return false
        nextLastResort = now + 30 * 60_000L
        return true
    }

    private companion object { val waits = longArrayOf(3_000, 10_000, 60_000, 600_000) }
}

/**
 * Android tells players to pause when headphones go away, but skips that message while an audio
 * policy such as Sukut's is registered. Sukut then has to send the pause itself.
 */
internal object UnpluggedPause {
    /** [removed]: a removed output was the one playing. [left]: output classes still connected. */
    fun needed(removed: Boolean, playedOn: Int, left: List<Int>, playing: Boolean) =
        removed && playing && playedOn > 0 && left.none { it > 0 }
}
