package org.openoffline.translator.inference

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** Keep HybridOCR's paragraph thresholds, but separate adjacent cells from prose. */
object OcrLayout {
    fun group(input:List<OcrBlock>):List<OcrBlock> {
        val ordered=input.sortedBy { it.top }
        // A little tilt can reverse the order of cells within the next row. Both prices
        // then appear consecutively in top order. Mark their rows before merging lines.
        val paired=BooleanArray(ordered.size)
        for(i in 1 until ordered.size) {
            val a=ordered[i-1]
            val b=ordered[i]
            if(a.right>b.left && b.right>a.left)continue
            val overlap=min(a.bottom,b.bottom)-b.top
            if(overlap>0f && overlap>=max(a.bottom-a.top,b.bottom-b.top)/2) {
                paired[i-1]=true
                paired[i]=true
            }
        }
        val output=mutableListOf<OcrBlock>()
        for((i,block) in ordered.withIndex()){
            val last=output.lastOrNull()
            if(last!=null && !paired[i] && !paired[i-1] &&
                block.right>last.left && last.right>block.left && block.bottom>last.bottom){
                val gap=block.top-last.bottom
                if(abs(last.left-block.left)<.025f && gap>=-.002f && gap<(block.bottom-block.top)*.65f && block.bottom-last.top<.23f && last.text.length+block.text.length<400){
                    output[output.lastIndex]=OcrBlock(last.text+"\n"+block.text,min(last.left,block.left),last.top,max(last.right,block.right),block.bottom)
                    continue
                }
            }
            output+=block
        }
        return output
    }
}
