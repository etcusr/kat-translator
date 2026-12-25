package org.openoffline.translator.android
import org.junit.Assert.*
import org.junit.Test
class RecognitionCalibrationPolicyTest {
    private fun score(id:String,edits:Int,cost:Long,critical:Int=0,complete:Int=4)=
        CalibrationPolicy.Score(id,edits,100,critical,complete,4,cost,100)
    @Test fun qualityGatesBeforeSpeed() {
        assertEquals("better",CalibrationPolicy.choose(listOf(score("fast",10,10),score("better",1,500)), "fast"))
        assertEquals("fast",CalibrationPolicy.choose(listOf(score("fast",2,10),score("better",1,500)), "better"))
        assertEquals("better",CalibrationPolicy.choose(listOf(score("fast",0,10,critical=1),score("better",2,500)), "fast"))
        assertNull(CalibrationPolicy.choose(listOf(score("partial",0,10,complete=1)),null))
    }
    @Test fun normalizedUnicodeWordsAndCriticalTokens() {
        assertEquals(listOf("нет","70","км"),CalibrationPolicy.tokens("Нет, 70 км!"))
        assertEquals(1,CalibrationPolicy.edits(listOf("не","разрешено"),listOf("разрешено")))
        assertEquals(0,CalibrationPolicy.edits(CalibrationPolicy.tokens("Не сегодня."),CalibrationPolicy.tokens("НЕ сегодня")))
    }
    @Test fun fingerprintVersionLanguageMemoryAndRepairInvalidate() {
        fun k(l:String="ru",m:Long=8_000_000_000,v:String="34",r:Boolean=false)=CalibrationPolicy.signature(l,m,"device",v,emptyList(),r)
        assertNotEquals(k(),k(l="uk"));assertNotEquals(k(),k(m=16_000_000_000));assertNotEquals(k(),k(v="35"));assertNotEquals(k(),k(r=true))
    }
}
