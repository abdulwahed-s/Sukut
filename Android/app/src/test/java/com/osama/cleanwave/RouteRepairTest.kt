package com.osama.cleanwave

import org.junit.Assert.*
import org.junit.Test

class RouteRepairTest {
    @Test fun controlJitterWhileAudioAdvancesNeverRestartsTheTrack() {
        val r=RouteRepair()
        for (period in listOf(1000L,5000L)) {
            repeat(3600) { i ->
                assertFalse(r.tryRepair(i*period,true,i*period*48,i%4<2))
            }
        }
    }
    @Test fun dryStallRequiresConfirmationAndHasCooldown() {
        val r=RouteRepair()
        assertFalse(r.tryRepair(1000,true,1000,true))
        assertFalse(r.tryRepair(2000,true,1000,false))
        assertTrue(r.tryRepair(3000,true,1000,false))
        repeat(5) { assertFalse(r.tryRepair(4000L+it*1000,true,1000,true)) }
        r.resetProgress()
        repeat(10) { assertFalse(r.tryRepair(70000L+it*1000,false,1000,true)) }
        repeat(10) { assertFalse(r.tryRepair(80000L+it*1000,true,null,true)) }
    }
    @Test fun shortOutputIsRebuiltAtOnceThenLessAndLessOften() {
        val r=OutputRepair()
        assertFalse(r.tryShort(0,false))
        val rebuilt=(1..700).filter { r.tryShort(it*1000L,true) }
        assertEquals(listOf(1,4,14,74,674),rebuilt)
        // A minute of good sound starts the count again.
        for (i in 701..761) assertFalse(r.tryShort(i*1000L,false))
        assertTrue(r.tryShort(762_000,true))
    }
    @Test fun lastResortHappensOncePerHalfHour() {
        val r=OutputRepair()
        assertFalse(r.tryLastResort(1000,false))
        assertEquals(listOf(2,1802,3602),(2..3700).filter { r.tryLastResort(it*1000L,true) })
    }
    @Test fun pausesOnlyWhenTheSoundWouldMoveToTheSpeaker() {
        assertTrue(UnpluggedPause.needed(true,1,listOf(0,0),true))
        assertTrue(UnpluggedPause.needed(true,2,listOf(0),true))
        assertFalse("other headphones remain",UnpluggedPause.needed(true,1,listOf(0,2),true))
        assertFalse("another device was removed",UnpluggedPause.needed(false,1,listOf(0),true))
        assertFalse("already on the speaker",UnpluggedPause.needed(true,0,listOf(0),true))
        assertFalse("nothing is playing",UnpluggedPause.needed(true,1,listOf(0),false))
    }
}
