package org.openoffline.translator.android.packages
import org.junit.Assert.*
import org.junit.Test

class ApprovedTransferResumeTest {
    private val now=1000000000L
    private val a=ApprovedTransferResume.Approval("hash",100L,now-1)
    private fun eligible(approval:ApprovedTransferResume.Approval?=a,id:String="hash",bytes:Long=100,phase:PackagePhase=PackagePhase.PAUSED)=
        ApprovedTransferResume.mayResume(approval,id,bytes,phase,now)
    @Test fun exactPreviouslyApprovedPartialOnly() {
        assertTrue(eligible())
        assertFalse(eligible(null))
        assertFalse(eligible(id="changed"))
        assertFalse(eligible(bytes=101))
        assertFalse(eligible(phase=PackagePhase.ERROR))
        assertFalse(eligible(phase=PackagePhase.ABSENT))
        assertFalse(eligible(approval=a.copy(grantedAt=now+1)))
        assertFalse(eligible(approval=a.copy(grantedAt=now-24L*60*60*1000-1)))
        assertEquals(a,ApprovedTransferResume.Approval.parse(a.encode()))
        assertNull(ApprovedTransferResume.Approval.parse("broken"))
    }
    @Test fun offlineOnlyWhenComplete() {
        assertTrue(ApprovedTransferResume.networkPermits(0,DownloadNetworkState.OFFLINE))
        assertFalse(ApprovedTransferResume.networkPermits(1,DownloadNetworkState.OFFLINE))
        assertFalse(ApprovedTransferResume.networkPermits(1,DownloadNetworkState.CELLULAR))
        assertFalse(ApprovedTransferResume.networkPermits(1,DownloadNetworkState.EXPENSIVE))
        assertTrue(ApprovedTransferResume.networkPermits(1,DownloadNetworkState.WIFI))
    }
}
