package org.openoffline.translator.android

import org.junit.Assert.assertEquals
import org.junit.Test
import org.openoffline.translator.android.SpaceGesture.Result.*

class SpaceGestureTest {
    private fun gesture() = SpaceGesture(8f, 36f)

    @Test fun smallJitterIsSpace() {
        assertEquals(SPACE, gesture().finish(7f, -3f))
    }

    @Test fun horizontalBothWays() {
        assertEquals(SWITCH, gesture().finish(36f, 0f))
        assertEquals(SWITCH, gesture().finish(-80f, 12f))
    }

    @Test fun shortDragsAndReversalsDoNotType() {
        assertEquals(IGNORE, gesture().finish(-35f, 1f))
        assertEquals(IGNORE, gesture().apply { move(82f, 0f) }.finish(0f, 0f))
    }

    @Test fun verticalOrCancelledMotionDoesNothing() {
        assertEquals(IGNORE, gesture().finish(48f, -36f))
        assertEquals(IGNORE, gesture().apply { move(0f, 42f) }.finish(90f, 10f))
        assertEquals(IGNORE, gesture().apply { cancel() }.finish(80f, 6f))
    }
}
