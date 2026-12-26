package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class AudioImportCommitTest {
    @Test fun commitOnlyAfterOwnerAcceptsAndCanRetry() {
        val commits=AtomicInteger()
        val current=AtomicBoolean(false)
        val post:(Runnable)->Boolean={it.run();true}
        fun tryCommit()=AudioImportCommit.apply(post,{false},current::get,{0L}) {commits.incrementAndGet()}
        assertFalse(tryCommit());assertEquals(0,commits.get())
        current.set(true)
        assertTrue(tryCommit());assertEquals(1,commits.get())
        assertFalse(AudioImportCommit.apply({false},{false},{true},{0L}){commits.incrementAndGet()})
        assertEquals(1,commits.get())
    }
    @Test fun cancellationRetiresAQueuedCallbackEvenAfterNextRequestResetsFlag() {
        val owner=LinkedBlockingQueue<Runnable>()
        val worker=Executors.newSingleThreadExecutor()
        val cancelled=AtomicBoolean(false);val commits=AtomicInteger()
        try {
            val result=worker.submit<Boolean> {AudioImportCommit.apply(owner::add,cancelled::get,{true},
                {System.nanoTime()/1_000_000L},maxWaitMillis=4000,pollMillis=10){commits.incrementAndGet()}}
            val pending=requireNotNull(owner.poll(2,TimeUnit.SECONDS))
            cancelled.set(true)
            assertFalse(result.get(5,TimeUnit.SECONDS))
            // A new import can reset cancellation before the old main-thread post is delivered.
            cancelled.set(false);pending.run()
            assertEquals(0,commits.get())
            assertTrue(AudioImportCommit.apply({it.run();true},cancelled::get,{true},{0L}){commits.incrementAndGet()})
            assertEquals(1,commits.get())
        } finally {worker.shutdownNow()}
    }
    @Test fun timedOutUiHandoffCannotPublishLater() {
        val owner=LinkedBlockingQueue<Runnable>();val reads=AtomicInteger();val commits=AtomicInteger()
        try {
            AudioImportCommit.apply(owner::add,{false},{true},
                {if(reads.getAndIncrement()==0)0L else 100L},maxWaitMillis=30,pollMillis=10){commits.incrementAndGet()}
            fail("A stalled UI handoff must time out")
        } catch(_:TimeoutException) {}
        requireNotNull(owner.poll()).run()
        assertEquals(0,commits.get())
    }
    @Test fun modeChangeAtDispatchRejectsStaleDecodedSelection() {
        val owner=LinkedBlockingQueue<Runnable>();val worker=Executors.newSingleThreadExecutor()
        val current=AtomicBoolean(true);val commits=AtomicInteger()
        try {
            val result=worker.submit<Boolean> {AudioImportCommit.apply(owner::add,{false},current::get,
                {System.nanoTime()/1_000_000L},maxWaitMillis=4000,pollMillis=10){commits.incrementAndGet()}}
            val pending=requireNotNull(owner.poll(2,TimeUnit.SECONDS));current.set(false);pending.run()
            assertFalse(result.get(5,TimeUnit.SECONDS));assertEquals(0,commits.get())
        } finally {worker.shutdownNow()}
    }
}
