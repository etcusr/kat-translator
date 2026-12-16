package org.openoffline.translator.android

import org.openoffline.translator.inference.IndexQualityPreparation
import org.openoffline.translator.inference.IndexRequest
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.util.Locale

class IndexQualityPreparationTest {
    @Test fun sharedRequestsMatchApple() {
        var root=File(System.getProperty("user.dir"))
        while(!File(root,"tests/fixtures/index-quality-requests.json").isFile)
            root=root.parentFile ?: error("fixture missing")
        val cases=JSONObject(File(root,"tests/fixtures/index-quality-requests.json").readText()).getJSONArray("cases")
        assertTrue(cases.length()>=87)
        for(i in 0 until cases.length()) {
            val f=cases.getJSONObject(i)
            val id=f.getString("id")
            val original=f.getString("text");val source=f.getString("source");val target=f.getString("target")
            val enabled=f.getBoolean("enabled")
            val prepared=IndexQualityPreparation.prepare(original,source,target,enabled)
            assertEquals(id,f.getString("route"),prepared?.route?.name?.lowercase(Locale.ROOT) ?: "baseline")
            val request=IndexRequest.qualityCandidate(original,source,target,enabled) ?: IndexRequest(original,target)
            assertEquals(id,f.getString("prefix"),request.prefix)
            assertEquals(id,f.getString("preparedText"),request.text)
            assertEquals(id,f.getString("suffix"),request.suffix)
            assertNull(id,IndexRequest.qualityCandidate(original,source,target,false))
        }
        assertNull(IndexRequest.qualityCandidate("Meet me at half past six.","auto","ru"))
    }
}
