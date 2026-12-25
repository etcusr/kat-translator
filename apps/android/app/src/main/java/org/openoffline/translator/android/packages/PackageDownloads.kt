package org.openoffline.translator.android.packages

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.ContextCompat

/** Process-wide owner shared by UI and service: never opens a second repository lock. */
object PackageDownloads {
    @Volatile private var instance: PackageRepository? = null

    fun repository(context: Context): PackageRepository = instance ?: synchronized(this) {
        instance ?: PackageRepository(context.applicationContext).also { instance = it }
    }

    /** Call from a visible Activity/user action, as required by Android 12+ FGS rules. */
    fun start(context: Context, id: String) = launch(context, PackageDownloadService.START, id)
    fun importFile(context: Context, id: String, uri: Uri) = launch(context, PackageDownloadService.IMPORT, id, uri)
    fun pause(context: Context, id: String) { repository(context).pause(id) }
    fun cancel(context: Context, id: String) { repository(context).cancel(id) }
    fun remove(context: Context, id: String) { repository(context).remove(id) }
    fun pauseAll(context: Context) { repository(context).pauseAll() }
    fun cancelAll(context: Context) { repository(context).cancelAll() }
    internal fun startAll(context: Context, ids: Collection<String>, approved: DownloadNetwork?) {
        val unique = ids.distinct()
        if (unique.isEmpty()) return
        val repository = repository(context)
        require(unique.all { id -> repository.catalog.any { it.id == id && it.unavailableReason == null } }) { "Package is unavailable" }
        repository.checkSpace(unique)
        // Runtime release runs between the tap and this visible-activity handoff.
        if (repository.maximumDownloadBytes(unique) > 0) {
            DownloadAccess.requireApproved(DownloadAccess.snapshot(context), approved, DownloadAccess.allowCellular(context))
        }
        // A persistent approval covers only the exact packages already authorized on
        // unmetered transport; never reuse cellular approval after an interruption.
        if(approved?.state?.canDownload(false)==true)repository.approveUnmeteredResume(unique)
        else unique.forEach(repository::revokeResume)
        try { launchBatch(context,unique,approved?.state?.requiresCellularConsent==true) }
        catch(e:Exception) { unique.forEach(repository::revokeResume);throw e }
    }

    /** Invoked from a visible foreground, never a background service restart. */
    internal fun resumeApproved(context:Context,ids:List<String>,approved:DownloadNetwork) {
        val repository=repository(context)
        require(ids.isNotEmpty() && ids.all { it in repository.approvedResumableIds(approved.state) })
        repository.checkSpace(ids)
        if(repository.maximumDownloadBytes(ids)>0)DownloadAccess.requireApproved(DownloadAccess.snapshot(context),approved,false)
        launchBatch(context,ids,false)
    }

    private fun launchBatch(context:Context,ids:List<String>,allowMetered:Boolean) {
        ContextCompat.startForegroundService(context, Intent(context, PackageDownloadService::class.java)
            .setAction(PackageDownloadService.START_BATCH)
            .putExtra(PackageDownloadService.ALLOW_METERED, allowMetered)
            .putStringArrayListExtra(PackageDownloadService.PACKAGE_IDS, ArrayList(ids)))
    }

    private fun launch(context: Context, action: String, id: String, uri: Uri? = null) {
        val repository = repository(context)
        require(repository.catalog.any { it.id == id && it.unavailableReason == null }) { "Package is unavailable" }
        if (action == PackageDownloadService.START && repository.maximumDownloadBytes(listOf(id)) > 0) DownloadAccess.requireNetwork(context)
        ContextCompat.startForegroundService(context, Intent(context, PackageDownloadService::class.java).apply {
            this.action = action
            putExtra(PackageDownloadService.PACKAGE_ID, id)
            data = uri
            if (uri != null) addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        })
    }
}
