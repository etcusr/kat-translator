package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test
import org.openoffline.translator.inference.OcrBlock
import org.openoffline.translator.inference.OcrLayout

class PhotoReadingTest {
    private data class Page(val input: Map<String, OcrBlock>, val expected: List<String>)

    private val pages = requireNotNull(javaClass.getResourceAsStream("/photo-reading.txt"))
        .bufferedReader().useLines { lines -> lines.filterNot { it.startsWith("#") }.toList() }
        .joinToString("\n").trim().split("\n\n").associate { section ->
            val header = section.lines().first().split(" ")
            val boxes = section.lines().drop(1).associate { line ->
                val fields = line.split(" ", limit = 6)
                val (l, t, r, b) = fields.slice(1..4).map { it.toFloat() / 1000 }
                fields[0] to OcrBlock(fields[5].replace("\\n", "\n"), l, t, r, b)
            }
            header.first() to Page(boxes, header.drop(1))
        }

    private fun checkPage(name: String) {
        val page = pages.getValue(name)
        val original = page.input.values.toList()
        // The direction of the translation deliberately differs from its source.
        val labels = page.input.mapValues { (id, _) ->
            if (name == "rtl") "Item $id\n12.50" else "رقم $id\n١٢٫٥٠"
        }
        val raw = labels.values.joinToString("\n")
        val shown = photoSheetText(original, labels.values.toList(), raw)
        assertEquals(name, page.expected.joinToString("\n") { labels.getValue(it) }, shown)
        assertEquals(page.input.values.toList(), original)
    }

    @Test fun twoColumnsUnderHeadingKeepTheirExistingParagraphOrder() = checkPage("document")
    @Test fun singleColumnKeepsItsOrder() = checkPage("single")
    @Test fun alignedRowsReadFromTheLeft() = checkPage("grid")
    @Test fun tiltedRowsKeepDatesAndDecimalValuesIntact() = checkPage("mild-tilt")
    @Test fun rightToLeftRowsStartAtTheRightEvenWithNumbers() = checkPage("rtl")
    @Test fun steepTiltKeepsProviderOrder() = checkPage("steep-tilt")
    @Test fun alreadyColumnMajorTextStaysInThatOrder() = checkPage("column-major")

    @Test fun closeMenuRowsKeepEachPriceBesideItsOwnItemAfterGrouping() {
        val blocks = OcrLayout.group(listOf(
            OcrBlock("Tea", .10f, .100f, .32f, .150f),
            OcrBlock("12.50", .70f, .105f, .90f, .155f),
            OcrBlock("18.00", .70f, .165f, .90f, .215f),
            OcrBlock("Coffee", .10f, .170f, .32f, .220f),
            OcrBlock("Water", .10f, .230f, .32f, .280f),
            OcrBlock("2.00", .70f, .235f, .90f, .285f)
        ))
        val labels = blocks.map { it.text }
        val raw = labels.joinToString("\n")
        assertEquals("Tea\n12.50\nCoffee\n18.00\nWater\n2.00", photoSheetText(blocks, labels, raw))
        val invalid = listOf(blocks.first().copy(top = Float.NaN)) + blocks.drop(1)
        assertEquals(raw, photoSheetText(invalid, labels, raw))
    }

    @Test fun ambiguousOrIncompletePagesKeepTheirExactText() {
        val grid = pages.getValue("grid").input.values.toList()
        fun keep(boxes: List<OcrBlock>) {
            val labels = boxes.indices.map { "item $it" }
            val raw = labels.joinToString("\n")
            assertEquals(raw, photoSheetText(boxes, labels, raw))
        }
        keep(grid.dropLast(1))
        keep(grid.take(4))
        keep(grid.map { it.copy(text = "١٢٫٥٠") })
        keep(grid.map { it.copy(text = "two words") })
        keep(grid.map { it.copy(text = "line\nbreak") })
        keep(grid.dropLast(1) + grid.last().copy(text = "שלום"))
        keep(grid.dropLast(1) + grid.last().copy(right = .72f))
        keep(grid.dropLast(1) + grid.last().copy(top = .21f))
        keep(grid.dropLast(1) + grid.last().copy(left = .36f, right = .54f))
        val supplied = "keep\nthis\n"
        assertEquals(supplied, photoSheetText(grid, listOf("different"), supplied))
        assertEquals(supplied, photoSheetText(grid, grid.map { it.text }, supplied))
    }

    private fun newspaper(rtl: Boolean = false): List<OcrBlock> {
        val title = if (rtl) "أخبار اليوم" else "Daily report"
        val text = if (rtl) "صباح الخير" else "Full sentence"
        return buildList {
            add(OcrBlock(title, .08f, .02f, .94f, .1f))
            repeat(3) { row ->
                val y = .22f + row * .15f
                add(OcrBlock("$text $row", .58f, y, .94f, y + .05f))
                add(OcrBlock("$text $row", .05f, y + .02f, .43f, y + .07f))
            }
        }
    }

    @Test fun columnsRequireAnExplicitChoiceAndAlwaysKeepTheHeadingFirst() {
        for (rtl in listOf(false, true)) {
            val input = newspaper(rtl)
            val labels = input.indices.map { "$it\n12,50" }
            val standard = labels.joinToString("\n")
            assertEquals(standard, photoSheetText(input, labels, standard))
            val order = if (rtl) listOf(0, 1, 3, 5, 2, 4, 6) else listOf(0, 2, 4, 6, 1, 3, 5)
            assertEquals(order.joinToString("\n") { labels[it] }, photoColumnText(input, labels, standard))
        }
    }

    @Test fun noColumnControlForMissingGutterOrUncertainDocument() {
        val page = newspaper()
        fun skip(input: List<OcrBlock>) {
            val labels = input.indices.map(Int::toString)
            assertNull(photoColumnText(input, labels, labels.joinToString("\n")))
        }
        skip(page.drop(1))
        skip(page.dropLast(1))
        skip(page.map { if (it.left == .05f) it.copy(right = .55f) else it })
        skip(page.map { it.copy(text = "Coffee") })
        skip(page.map { it.copy(text = "123") })
        skip(page.dropLast(1) + page.last().copy(text = "نص عربي"))
        skip(page.dropLast(1) + page.last().copy(top = .22f))
        skip(page.dropLast(1) + page.last().copy(bottom = Float.NaN))
        skip(listOf(page.first().copy(right = .37f)) + page.drop(1))
        skip(listOf(0, 2, 4, 6, 1, 3, 5).map { page[it] })
        skip(pages.getValue("grid").input.values.toList())
        skip(pages.getValue("single").input.values.toList())
        assertNull(photoColumnText(page, page.map { it.text }, "different result"))
    }
}
