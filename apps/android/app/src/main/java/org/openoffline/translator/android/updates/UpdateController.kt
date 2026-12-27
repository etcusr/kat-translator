package org.openoffline.translator.android.updates

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.os.SystemClock
import android.provider.Settings
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

internal enum class UpdatePhase {
    Idle, Restoring, Checking, UpToDate, Incompatible, Available, Downloading, Verifying, Ready,
    Preparing, AwaitingConfirmation, Installing, Cancelling, Failed;

    val allowsCheck: Boolean get() = when (this) {
        Idle, UpToDate, Incompatible, Available, Ready, Failed -> true
        else -> false
    }
}
internal enum class UpdateFailure { Network, Integrity, Storage, Install, Permission }
internal data class UpdateState(
    val phase: UpdatePhase = UpdatePhase.Idle,
    val release: UpdateRelease? = null,
    val downloaded: Long = 0,
    val failure: UpdateFailure? = null,
    val confirmationReady: Boolean = false
)

/** One process-wide owner of the app-update cache and installer session, separate from translation/model data. */
internal class UpdateController private constructor(private val context: Context) {
    companion object {
        const val CALLBACK = "org.openoffline.translator.android.UPDATE_INSTALL_RESULT"
        private const val SESSION = "session"
        private const val TARGET_CODE = "targetCode"
        @Volatile private var instance: UpdateController? = null
        fun get(context: Context): UpdateController = instance ?: synchronized(this) {
            instance ?: UpdateController(context.applicationContext).also { instance = it }
        }
    }

    val enabled: Boolean = context.packageName == UpdateChannel.PACKAGE &&
        runCatching { context.packageManager.getInstallSourceInfo(context.packageName).installingPackageName }
            .getOrNull() != "com.android.vending"
    private val preferences = context.getSharedPreferences("kat.direct.update", Context.MODE_PRIVATE)
    private val cadence = UpdateCadenceStore(preferences)
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val client = UpdateClient()
    private val validator = ApkValidation(context)
    private val directory = File(context.noBackupFilesDir, "kat-app-update-v1")
    private val savedUpdate = DownloadedUpdate(directory, validator::verify)
    private val apk get() = savedUpdate.apk
    private var checkAfterRestore = false
    private var active: UpdateCancellation? = null
    private var checkingAutomatically = false
    private var displayedOfferCode: Long? = null
    private var confirmation: Intent? = null
    private var resumedActivity: WeakReference<Activity>? = null
    private var updatePage: WeakReference<Activity>? = null
    private var installOrigin: WeakReference<Activity>? = null
    @Volatile private var initiatingSession = -1
    private val installer get() = context.packageManager.packageInstaller
    private val sessionId get() = preferences.getInt(SESSION, -1)

    /** Only the exact persisted session owned by this app for its own package may be abandoned. */
    private fun ownedSession(id: Int): PackageInstaller.SessionInfo? =
        runCatching { installer.getSessionInfo(id) }.getOrNull()?.takeIf {
            it.installerPackageName == context.packageName && it.appPackageName == UpdateChannel.PACKAGE
        }

    private val bootCount = runCatching { Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1) }.getOrDefault(-1)

    var automatic by mutableStateOf(enabled && cadence.automatic)
        private set
    var foregroundVisible by mutableStateOf(false)
        private set
    var offer by mutableStateOf<UpdateRelease?>(null)
        private set
    var state by mutableStateOf(UpdateState(
        if (enabled && sessionId >= 0) UpdatePhase.AwaitingConfirmation else UpdatePhase.Idle
    ))
        private set

    init {
        if (enabled) {
            // Older versions left no descriptor to authenticate a cached APK on restart.
            worker.execute { File(context.cacheDir, "kat-app-update-v1").deleteRecursively() }
            if (sessionId < 0) restore(UpdateState())
        }
    }

    private fun restore(fallback: UpdateState, failure: UpdateFailure? = null) {
        state = UpdateState(UpdatePhase.Restoring)
        worker.execute {
            val saved = savedUpdate.restore()
            main.post {
                state = if (saved == null) fallback else
                    UpdateState(UpdatePhase.Ready, saved, saved.size, failure)
                if (checkAfterRestore) {
                    checkAfterRestore = false
                    if (foregroundVisible) foreground()
                }
            }
        }
    }

    fun activityResumed(activity: Activity) {
        if (enabled) {
            resumedActivity = WeakReference(activity)
            foregroundVisible = true
        }
    }

    fun activityPaused(activity: Activity) {
        if (resumedActivity?.get() === activity) {
            resumedActivity = null
            foregroundVisible = false
        }
    }

    fun updatePageVisible(context: Context, visible: Boolean) {
        val activity = findActivity(context) ?: return
        if (visible) {
            updatePage = WeakReference(activity)
            if (foregroundVisible && resumedActivity?.get() === activity) offer?.let { dismissOffer(it.versionCode) }
        } else if (updatePage?.get() === activity) updatePage = null
    }

    private fun findActivity(context: Context): Activity? {
        var current = context
        while (current is ContextWrapper) {
            if (current is Activity) return current
            val base = current.baseContext
            if (current === base) return null
            current = base
        }
        return current as? Activity
    }

    private fun now() = UpdateClockMark(System.currentTimeMillis(), SystemClock.elapsedRealtime(), bootCount)

    fun offerShown(code: Long) {
        if (!foregroundVisible || offer?.versionCode != code || displayedOfferCode == code) return
        // Mark only actual visible offers, not a result that arrived behind onboarding/another app.
        cadence.rememberOffer(code, now())
        displayedOfferCode = code
    }

    fun dismissOffer(code: Long) {
        if (offer?.versionCode != code) return
        cadence.rememberOffer(code, now())
        offer = null
        displayedOfferCode = null
    }

    fun changeAutomatic(value: Boolean) {
        if (!enabled) return
        automatic = value
        cadence.changeAutomatic(value)
        if (value) foreground() else {
            offer = null
            displayedOfferCode = null
            // Opt-out also cancels an outstanding automatic metadata request, never a manual download.
            if (checkingAutomatically && state.phase == UpdatePhase.Checking) cancel()
        }
    }

    /** Foreground-only metadata checks. No scheduled jobs, telemetry, or APK download without a tap. */
    fun foreground() {
        if (!enabled) return
        if (state.phase == UpdatePhase.Restoring) {
            checkAfterRestore = true
            return
        }
        if (active == null && state.phase in setOf(UpdatePhase.AwaitingConfirmation, UpdatePhase.Installing) && sessionId >= 0 &&
            ownedSession(sessionId) == null) {
            val target = preferences.getLong(TARGET_CODE, Long.MAX_VALUE)
            val installed = runCatching { validator.current().versionCode }.getOrDefault(0L)
            clearSession()
            confirmation = null
            if (installed >= target) {
                state = UpdateState(UpdatePhase.UpToDate)
                worker.execute { savedUpdate.clear() }
            } else {
                restore(UpdateState(UpdatePhase.Failed, state.release, failure = UpdateFailure.Install))
                return
            }
        }
        if (foregroundVisible && UpdateCadence.mayCheck(false, automatic, now(), cadence.lastCheck()) && canCheck())
            startCheck(manual = false)
    }

    private fun canCheck(): Boolean = active == null && sessionId < 0 && state.phase.allowsCheck

    fun check() = startCheck(manual = true)

    private fun startCheck(manual: Boolean) {
        if (!enabled || !canCheck() || !UpdateCadence.mayCheck(manual, automatic, now(), cadence.lastCheck())) return
        cadence.rememberCheck(now())
        // A manual check is an explicit interaction with the release; never stack a second offer.
        offer = null
        displayedOfferCode = null
        val token = UpdateCancellation()
        active = token
        checkingAutomatically = !manual
        val ready = state.takeIf { it.phase == UpdatePhase.Ready }
        state = UpdateState(UpdatePhase.Checking)
        worker.execute {
            try {
                val release = client.check(token)
                val code = validator.current().versionCode
                token.check()
                val phase = when (UpdateChannel.eligibility(release, code, Build.VERSION.SDK_INT, Build.SUPPORTED_ABIS.toSet())) {
                    UpdateEligibility.Newer -> UpdatePhase.Available
                    UpdateEligibility.UpToDate -> UpdatePhase.UpToDate
                    UpdateEligibility.Incompatible -> UpdatePhase.Incompatible
                }
                finishCheck(token, UpdateState(phase, release), code, manual, ready)
            } catch (_: UpdateStopped) {
                finish(token, ready ?: UpdateState())
            } catch (error: Exception) {
                val failure = classify(error, UpdateFailure.Network)
                finish(token, when {
                    token.isCancelled -> ready ?: UpdateState()
                    ready != null -> if (manual) ready.copy(failure = failure) else ready
                    else -> UpdateState(UpdatePhase.Failed, failure = failure)
                })
            }
        }
    }

    fun download() {
        val release = state.release ?: return
        if (!enabled || active != null || sessionId >= 0 || state.phase !in setOf(UpdatePhase.Available, UpdatePhase.Failed)) return
        if (offer?.versionCode == release.versionCode) dismissOffer(release.versionCode)
        val token = UpdateCancellation()
        active = token
        state = UpdateState(UpdatePhase.Downloading, release)
        worker.execute {
            var fallback = UpdateFailure.Network
            try {
                savedUpdate.clear()
                if (!directory.mkdirs() && !directory.isDirectory) throw UpdateStorageFailure()
                // Space for private APK plus the OS staging session, with some headroom.
                if (StatFs(directory.path).availableBytes < release.size * 2 + 64 * 1024 * 1024L) throw UpdateStorageFailure()
                val code = validator.current().versionCode
                if (UpdateChannel.eligibility(release, code, Build.VERSION.SDK_INT, Build.SUPPORTED_ABIS.toSet()) != UpdateEligibility.Newer)
                    throw UpdateIntegrityFailure()
                var reportedAt = 0L
                client.download(release, apk, token) { bytes ->
                    val now = SystemClock.elapsedRealtime()
                    if (now - reportedAt >= 250 || bytes == release.size) {
                        reportedAt = now
                        main.post {
                            if (active === token && state.phase == UpdatePhase.Downloading)
                                state = UpdateState(UpdatePhase.Downloading, release, bytes)
                        }
                    }
                }
                token.check()
                main.post {
                    if (active === token && state.phase != UpdatePhase.Cancelling)
                        state = UpdateState(UpdatePhase.Verifying, release, release.size)
                }
                fallback = UpdateFailure.Integrity
                savedUpdate.complete(release)
                token.check()
                finish(token, UpdateState(UpdatePhase.Ready, release, release.size))
            } catch (_: UpdateStopped) {
                savedUpdate.clear()
                finish(token, UpdateState(UpdatePhase.Available, release))
            } catch (error: Exception) {
                savedUpdate.clear()
                finish(token, if (token.isCancelled) UpdateState(UpdatePhase.Available, release) else UpdateState(UpdatePhase.Failed, release, failure = classify(error, fallback)))
            }
        }
    }

    /** Only this explicit button can request unknown-app-source permission or create a session. */
    fun install(activity: Context) {
        val release = state.release ?: return
        if (!enabled || active != null || sessionId >= 0 || state.phase != UpdatePhase.Ready) return
        val origin = findActivity(activity) ?: return
        if (resumedActivity?.get() !== origin || updatePage?.get() !== origin || origin.isFinishing || origin.isDestroyed) return
        if (!runCatching { context.packageManager.canRequestPackageInstalls() }.getOrDefault(false)) {
            state = state.copy(failure = UpdateFailure.Permission)
            try { origin.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))) }
            catch (_: Exception) { /* Keep the explanation and verified file; never alter system security settings ourselves. */ }
            return
        }
        installOrigin = WeakReference(origin)
        val token = UpdateCancellation()
        active = token
        state = UpdateState(UpdatePhase.Preparing, release, release.size)
        worker.execute {
            var id = -1
            var committed = false
            try {
                // App-private bytes only. Revalidate package/version/signer right before platform handoff.
                validator.verify(apk, release)
                token.check()
                if (!context.packageManager.canRequestPackageInstalls()) throw SecurityException()
                if (StatFs(directory.path).availableBytes < release.size + 64 * 1024 * 1024L) throw UpdateStorageFailure()
                id = stageUpdateSession(installer, UpdateChannel.PACKAGE, apk, release, token, onCreated = { created ->
                    id = created
                    if (!preferences.edit().putInt(SESSION, created).putLong(TARGET_CODE, release.versionCode).commit())
                        throw UpdateStorageFailure()
                })
                installer.openSession(id).use { session ->
                    token.check()
                    // API 35+ requires a mutable status PendingIntent. It is explicit, never externally exposed,
                    // and the unexported receiver accepts only the persisted session ID.
                    val status = PendingIntent.getBroadcast(context, id,
                        Intent(context, UpdateInstallReceiver::class.java).setAction(CALLBACK),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)
                    token.check()
                    initiatingSession = id
                    session.commit(status.intentSender)
                    committed = true
                }
                // Hand-off is not success. Keep the verified file through the Android prompt.
                main.post {
                    if (active === token) {
                        active = null
                        // A result callback may already have arrived; do not overwrite it.
                        if (token.isCancelled && sessionId >= 0) {
                            val owned = sessionId
                            clearSession()
                            confirmation = null
                            worker.execute { if (ownedSession(owned) != null) runCatching { installer.abandonSession(owned) } }
                            restore(UpdateState(UpdatePhase.Available, release))
                        } else if (state.phase == UpdatePhase.Preparing)
                            state = UpdateState(UpdatePhase.AwaitingConfirmation, release)
                    }
                }
            } catch (_: UpdateStopped) {
                finish(token, UpdateState(UpdatePhase.Ready, release, release.size))
            } catch (error: Exception) {
                val failure = classify(error, UpdateFailure.Install)
                if (failure == UpdateFailure.Integrity) {
                    savedUpdate.clear()
                    finish(token, UpdateState(UpdatePhase.Failed, release, failure = failure))
                } else {
                    finish(token, UpdateState(UpdatePhase.Ready, release, release.size,
                        failure = failure.takeUnless { token.isCancelled }))
                }
            } finally {
                if (!committed) {
                    initiatingSession = -1
                    if (id >= 0) {
                        if (sessionId == id) preferences.edit().remove(SESSION).remove(TARGET_CODE).commit()
                        runCatching { installer.abandonSession(id) }
                    }
                }
            }
        }
    }

    /** Called only by the explicit private PendingIntent on the platform installer result. */
    @Suppress("DEPRECATION")
    fun installResult(intent: Intent) {
        if (!enabled || intent.action != CALLBACK) return
        val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        if (id < 0 || id != sessionId) return
        val reportedPackage = intent.getStringExtra(PackageInstaller.EXTRA_PACKAGE_NAME)
        if (reportedPackage != null && reportedPackage != UpdateChannel.PACKAGE) return
        when (val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                confirmation = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                state = UpdateState(UpdatePhase.AwaitingConfirmation, state.release, confirmationReady = confirmation != null)
                // The user already tapped Install. Open the OS confirmation immediately only while the
                // very same activity and update sheet remain visible; otherwise offer a Continue button.
                val origin = installOrigin?.get()
                if (id == initiatingSession && origin != null && resumedActivity?.get() === origin &&
                    updatePage?.get() === origin && active?.isCancelled != true &&
                    !origin.isFinishing && !origin.isDestroyed) confirm(origin)
            }
            PackageInstaller.STATUS_SUCCESS -> {
                clearSession()
                confirmation = null
                state = UpdateState(UpdatePhase.UpToDate)
                worker.execute { savedUpdate.clear() }
            }
            else -> {
                clearSession()
                confirmation = null
                restore(UpdateState(UpdatePhase.Failed, state.release, failure = UpdateFailure.Install),
                    if (status == PackageInstaller.STATUS_FAILURE_ABORTED) null else UpdateFailure.Install)
            }
        }
    }

    /** Never start the system confirmation from a background/process-restored callback. */
    fun confirm(activity: Context) {
        if (!enabled || state.phase != UpdatePhase.AwaitingConfirmation || sessionId < 0 || active?.isCancelled == true) return
        val visible = findActivity(activity) ?: return
        if (resumedActivity?.get() !== visible || updatePage?.get() !== visible || visible.isFinishing || visible.isDestroyed) return
        val action = confirmation ?: return
        try {
            visible.startActivity(action)
            confirmation = null
            state = UpdateState(UpdatePhase.Installing, state.release)
        } catch (_: Exception) {
            state = state.copy(failure = UpdateFailure.Install)
        }
    }

    fun cancel() {
        if (!enabled) return
        val release = state.release
        if (state.phase == UpdatePhase.AwaitingConfirmation && sessionId >= 0) {
            val id = sessionId
            confirmation = null
            clearSession()
            worker.execute {
                if (ownedSession(id) != null) runCatching { installer.abandonSession(id) }
            }
            restore(if (release != null) UpdateState(UpdatePhase.Available, release) else UpdateState())
            return
        }
        active?.let {
            state = UpdateState(UpdatePhase.Cancelling, release)
            it.cancel()
            return
        }
        if (state.phase == UpdatePhase.Ready) {
            state = if (release != null) UpdateState(UpdatePhase.Available, release) else UpdateState()
            worker.execute { savedUpdate.clear() }
        }
    }

    private fun finishCheck(token: UpdateCancellation, result: UpdateState, installedCode: Long, manual: Boolean,
                            ready: UpdateState?) {
        main.post {
            if (active !== token) return@post
            active = null
            checkingAutomatically = false
            if (token.isCancelled) {
                state = ready ?: UpdateState()
                return@post
            }
            val release = result.release
            if (release != null && ready != null) {
                ready.release?.reuseFor(release, installedCode)?.let {
                    state = UpdateState(UpdatePhase.Ready, it, it.size)
                    return@post
                }
            }
            if (ready != null) worker.execute { savedUpdate.clear() }
            state = result
            if (result.phase == UpdatePhase.Available && release != null) {
                val pageVisible = foregroundVisible && resumedActivity?.get() != null &&
                    updatePage?.get() === resumedActivity?.get()
                if (manual || pageVisible) {
                    // The user intentionally opened the update result; no unsolicited duplicate.
                    cadence.rememberOffer(release.versionCode, now())
                } else if (automatic && UpdateCadence.mayOffer(release.versionCode, installedCode, now(), cadence.lastOffer())) {
                    offer = release
                    displayedOfferCode = null
                }
            }
        }
    }

    private fun finish(token: UpdateCancellation, result: UpdateState) {
        main.post {
            if (active === token) {
                active = null
                checkingAutomatically = false
                state = result
            }
        }
    }

    private fun clearSession() {
        initiatingSession = -1
        installOrigin = null
        preferences.edit().remove(SESSION).remove(TARGET_CODE).apply()
    }

    private fun classify(error: Exception, fallback: UpdateFailure): UpdateFailure = when (error) {
        is UpdateStorageFailure -> UpdateFailure.Storage
        is UpdateIntegrityFailure -> UpdateFailure.Integrity
        else -> fallback
    }
}

/** Non-exported; only the platform gets the explicit session PendingIntent. */
class UpdateInstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = UpdateController.get(context).installResult(intent)
}
