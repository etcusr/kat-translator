package org.openoffline.translator.inference
import org.junit.Assert.*
import org.junit.Test
class OcrLayoutTest {
    @Test fun sharedAppleParagraphThresholdsMergeAdjacentAlignedLines(){
        val result=OcrLayout.group(listOf(OcrBlock("Second",.11f,.17f,.7f,.22f),OcrBlock("First",.1f,.1f,.6f,.15f)))
        assertEquals(1,result.size);assertEquals("First\nSecond",result.single().text)
        assertEquals(.1f,result.single().left,0f);assertEquals(.7f,result.single().right,0f)
    }
    @Test fun distinctColumnsAndDistantLinesRemainSeparate(){
        val input=listOf(OcrBlock("Left",.1f,.1f,.4f,.15f),OcrBlock("Right",.6f,.1f,.9f,.15f),OcrBlock("Footer",.1f,.8f,.9f,.85f))
        assertEquals(3,OcrLayout.group(input).size)
    }
    @Test fun paragraphSizeIsBoundedLikeApple(){
        assertEquals(2,OcrLayout.group(listOf(OcrBlock("A".repeat(250),.1f,.1f,.8f,.15f),OcrBlock("B".repeat(200),.1f,.17f,.8f,.22f))).size)
    }
    @Test fun baselineJitterDoesNotMergePricesOrNamesAcrossTableRows() {
        val cells=listOf(
            OcrBlock("Tea",.10f,.100f,.32f,.150f),
            OcrBlock("12.50",.70f,.105f,.90f,.155f),
            OcrBlock("18.00",.70f,.165f,.90f,.215f),
            OcrBlock("Coffee",.10f,.170f,.32f,.220f),
            OcrBlock("Water",.10f,.230f,.32f,.280f),
            OcrBlock("2.00",.70f,.235f,.90f,.285f)
        )
        val below=listOf(OcrBlock("First",.1f,.30f,.6f,.35f),OcrBlock("Second",.1f,.36f,.62f,.41f))
        val grouped=OcrLayout.group((cells+below).reversed())
        assertEquals(cells,grouped.take(cells.size))
        assertEquals("First\nSecond",grouped.last().text)
        assertEquals(cells.size+1,grouped.size)
    }

    @Test fun closeLeftEdgesCannotJoinDisjointLabelsOrShrinkABox() {
        val a=OcrBlock("A",.10f,.10f,.11f,.15f)
        val b=OcrBlock("B",.12f,.16f,.14f,.21f)
        val speck=OcrBlock(".",.10f,.149f,.11f,.1495f)
        assertEquals(listOf(a,b),OcrLayout.group(listOf(a,b)))
        assertEquals(listOf(a,speck),OcrLayout.group(listOf(a,speck)))
    }
}
