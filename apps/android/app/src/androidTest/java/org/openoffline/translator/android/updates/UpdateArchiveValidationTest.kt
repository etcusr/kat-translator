package org.openoffline.translator.android.updates

import android.content.ComponentName
import android.content.pm.PackageManager
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class UpdateArchiveValidationTest {
    @Suppress("DEPRECATION")
    @Test fun platformParsesTheActualInstalledArchiveAndRejectsSameVersion() {
        val inst = InstrumentationRegistry.getInstrumentation()
        assumeTrue(Build.HARDWARE == "ranchu" && InstrumentationRegistry.getArguments().getString("syntheticAppUpdate") == "1")
        val context = inst.targetContext
        val validator = ApkValidation(context)
        val current = validator.current()
        val source = File(context.applicationInfo.sourceDir)
        val archive = validator.inspect(source)
        assertTrue(current.signerSha256.isNotEmpty())
        assertEquals(current.signerSha256, archive.signerSha256)
        assertEquals(current.packageName, archive.packageName)
        assertEquals(current.versionCode, archive.versionCode)
        assertEquals(current.version, archive.version)
        assertEquals(setOf("arm64-v8a"), archive.abis)
        val release = UpdateRelease(current.version, current.versionCode, current.minSdk, source.length(), "0".repeat(64))
        assertThrows(UpdateIntegrityFailure::class.java) { validator.verify(source, release) }

        val receiver = context.packageManager.getReceiverInfo(ComponentName(context, UpdateInstallReceiver::class.java), 0)
        assertFalse(receiver.exported)
        val info = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
        assertTrue(info.requestedPermissions.orEmpty().contains("android.permission.REQUEST_INSTALL_PACKAGES"))
    }
}
