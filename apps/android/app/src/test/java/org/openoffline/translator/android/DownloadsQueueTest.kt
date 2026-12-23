package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test
import org.openoffline.translator.android.packages.*

class DownloadsQueueTest {
    @Test fun activePausedAndFailedPackagesStayInOneQueueAcrossCategories() {
        val template=PackageCatalog.voxPackage
        val catalog=listOf(
            template.copy(id="error",category=PackageCategory.OCR),
            template.copy(id="installed"),
            template.copy(id="paused",category=PackageCategory.VOICE),
            template.copy(id="queued",category=PackageCategory.RECOGNITION),
            template.copy(id="verifying"),
            template.copy(id="unavailable",unavailableReason="Not supported"),
            template.copy(id="absent"),
            template.copy(id="unseen")
        )
        val states=mapOf(
            "error" to PackageStatus(PackagePhase.ERROR),
            "installed" to PackageStatus(PackagePhase.INSTALLED),
            "paused" to PackageStatus(PackagePhase.PAUSED),
            "queued" to PackageStatus(PackagePhase.QUEUED),
            "verifying" to PackageStatus(PackagePhase.VERIFYING),
            "unavailable" to PackageStatus(PackagePhase.ERROR),
            "absent" to PackageStatus(PackagePhase.ABSENT)
        )
        assertEquals(listOf("queued","verifying","paused","error"),pendingDownloadPackages(catalog,states).map { it.id })
        val changed=states+("queued" to PackageStatus(PackagePhase.INSTALLED))+("paused" to PackageStatus(PackagePhase.DOWNLOADING))
        assertEquals(listOf("paused","verifying","error"),pendingDownloadPackages(catalog,changed).map { it.id })
        assertTrue(pendingDownloadPackages(catalog,emptyMap()).isEmpty())
    }
}
