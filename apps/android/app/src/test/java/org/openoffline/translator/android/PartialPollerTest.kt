package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class PartialPollerTest {
    @Test fun stoppingDuringReadRejectsTheLatePrefixAndDoesNotScheduleAnotherTick() {
        val queue = mutableListOf<Runnable>()
        lateinit var poller: PartialPoller
        poller = PartialPoller({ queue.add(it) }, { queue.remove(it) },
            { poller.stop(); "late" }, { fail("Unexpected preview: $it") })
        queue.removeAt(0).run()
        assertTrue(queue.isEmpty())
        poller.run()
        assertTrue(queue.isEmpty())
    }

    @Test fun reportsOnlyChangesAndTheConsumerCanStopFromItsOwnCallback() {
        val queue = mutableListOf<Runnable>()
        val inputs = listOf(null, "a", "a", "ab").iterator()
        val seen = mutableListOf<String>()
        lateinit var poller: PartialPoller
        poller = PartialPoller({ queue.add(it) }, { queue.remove(it) }, inputs::next) {
            seen.add(it)
            if (it == "ab") poller.stop()
        }
        repeat(4) { queue.removeAt(0).run() }
        assertEquals(listOf("a", "ab"), seen)
        assertTrue(queue.isEmpty())
    }
}
