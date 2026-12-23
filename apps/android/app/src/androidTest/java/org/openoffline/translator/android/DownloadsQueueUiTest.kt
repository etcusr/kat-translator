package org.openoffline.translator.android

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.packages.*

@RunWith(AndroidJUnit4::class)
class DownloadsQueueUiTest {
    @get:Rule val ui=createComposeRule()

    @Test fun queuedPausedAndErrorRowsUseOnlyExplicitActions() {
        val inst=InstrumentationRegistry.getInstrumentation()
        org.junit.Assume.assumeTrue(android.os.Build.HARDWARE=="ranchu" &&
            inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticQueueRow")=="1")
        val pack=PackageCatalog.voxPackage.copy(id="synthetic-queue",title="Synthetic queue entry",category=PackageCategory.OCR)
        var status by mutableStateOf(PackageStatus(PackagePhase.PAUSED,1000,pack.downloadBytes))
        var canStart by mutableStateOf(true)
        var starts=0
        var pauses=0
        var cancels=0
        val network=DownloadNetwork(DownloadNetworkState.WIFI,1L)
        val request=PackageDownloadRequest({network}) { ids,amount,approved ->
            assertEquals(listOf(pack.id),ids)
            assertEquals(pack.downloadBytes,amount)
            assertEquals(network,approved)
            starts++
            status=status.copy(phase=PackagePhase.DOWNLOADING)
        }
        ui.setContent {
            MaterialTheme(colorScheme=darkColorScheme()) {
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                    if(status.phase!=PackagePhase.ABSENT)DownloadQueueEntry(pack,status,"en",canStart,request,
                        pause={pauses++;status=status.copy(phase=PackagePhase.PAUSED)},
                        cancel={cancels++;status=status.copy(phase=PackagePhase.ABSENT)})
                }
            }
        }
        val resume=ui.onNodeWithTag("downloads.resume."+pack.id)
        val pause=ui.onNodeWithTag("downloads.pause."+pack.id)
        val cancel=ui.onNodeWithTag("downloads.cancel."+pack.id)
        resume.performScrollTo().assertIsDisplayed().assertTextContains("Resume download")
        pause.assertDoesNotExist()
        ui.runOnIdle { assertEquals(0,starts);canStart=false }
        resume.assertIsNotEnabled()
        ui.runOnIdle { canStart=true }
        resume.performClick()
        ui.runOnIdle { assertEquals(1,starts);assertEquals(0,pauses);assertEquals(0,cancels) }
        resume.assertDoesNotExist()
        pause.performScrollTo().assertIsDisplayed().performClick()
        ui.runOnIdle { assertEquals(1,pauses);assertEquals(1,starts) }
        resume.assertExists()
        cancel.performScrollTo().performClick()
        ui.runOnIdle { assertEquals(1,cancels);assertEquals(1,starts) }
        resume.assertDoesNotExist()
        pause.assertDoesNotExist()
        cancel.assertDoesNotExist()
        ui.runOnIdle { status=status.copy(phase=PackagePhase.ERROR) }
        resume.performScrollTo().assertTextContains("Download").performClick()
        ui.runOnIdle { assertEquals(2,starts);assertEquals(1,cancels) }
        pause.assertExists()
        InstrumentationRegistry.getInstrumentation().sendStatus(0,android.os.Bundle().apply {
            putString("stream","\nSynthetic download queue row actions exercised\n")
        })
    }
}
