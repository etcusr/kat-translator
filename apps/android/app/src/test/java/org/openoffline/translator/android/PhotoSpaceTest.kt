package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test
import org.openoffline.translator.inference.OcrBlock

class PhotoSpaceTest {
    private fun box(left: Float, top: Float, right: Float, bottom: Float) =
        OcrBlock("word", left, top, right, bottom)

    /** Original quadratic reference: exact geometry, independent of sorted lookup. */
    private fun reference(blocks: List<OcrBlock>): List<PhotoSpace> {
        val ends = blocks.map { box ->
            maxOf(box.right, blocks.filter { it.left > box.left && it.top < box.bottom && it.bottom > box.top }
                .minOfOrNull { it.left } ?: 1f)
        }
        return blocks.mapIndexed { i, box ->
            var top = 0f
            var bottom = 1f
            blocks.forEachIndexed { j, other ->
                if (other.left < ends[i] && ends[j] > box.left) {
                    if (other.bottom <= box.top) top = maxOf(top, (other.bottom + box.top) / 2)
                    if (other.top >= box.bottom) bottom = minOf(bottom, (other.top + box.bottom) / 2)
                }
            }
            PhotoSpace(top, ends[i], bottom)
        }
    }

    @Test fun densePagesMatchReferenceExactlyWithShuffledOverlappingBoxes() {
        val random = kotlin.random.Random(20261223)
        repeat(24) {
            val blocks = List(65 + it * 5) { i ->
                val left = if (i % 7 == 0) .2f else random.nextFloat() * .8f
                val top = if (i % 11 == 0) .3f else random.nextFloat() * .8f
                box(left, top, left + .01f + random.nextFloat() * .15f, top + .01f + random.nextFloat() * .15f)
            }.let { it + it.take(5) }.shuffled(random)
            assertEquals(reference(blocks), photoSpaces(blocks))
            assertEquals(reference(blocks.reversed()), photoSpaces(blocks.reversed()))
            val malformed = blocks + box(.8f, .8f, .2f, .2f)
            assertEquals(reference(malformed), photoSpaces(malformed))
        }
    }

    @Test fun rowAndColumnLimitsDoNotDependOnRecognitionOrder() {
        val blocks = listOf(
            box(.10f, .10f, .25f, .20f), box(.60f, .11f, .85f, .19f),
            box(.15f, .40f, .33f, .50f), box(.65f, .40f, .87f, .51f)
        )
        val spaces = photoSpaces(blocks)
        assertEquals(spaces, photoSpaces(blocks.reversed()).reversed())
        assertEquals(.60f, spaces.first().right)
        assertEquals(.30f, spaces.first().bottom, .0001f)
        assertEquals(spaces.first().bottom, spaces[2].top)
        assertEquals(1f, spaces.last().bottom)
    }

    @Test fun staggeredRowsShareOnlyTheirFreeSpace() {
        val upper = box(.08f, .15f, .45f, .23f)
        val lower = box(.6f, .25f, .85f, .34f)
        val (first, second) = photoSpaces(listOf(upper, lower))
        assertEquals(1f, first.right)
        assertTrue(first.bottom in upper.bottom..lower.top)
        assertEquals(first.bottom, second.top)
    }

    @Test fun overlappingSourceBoxesKeepTheirOwnWidth() {
        val left = box(.1f, .3f, .51f, .5f)
        val right = box(.5f, .29f, .9f, .51f)
        val spaces = photoSpaces(listOf(left, right))
        assertEquals(left.right, spaces.first().right)
        assertEquals(1f, spaces.last().right)
        assertTrue(photoSpaces(emptyList()).isEmpty())
    }
}
