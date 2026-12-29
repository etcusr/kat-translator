package org.openoffline.translator.android

import android.os.Handler

/** Read partial text on the main thread. The inference worker calls stop before publishing the final answer. */
internal class PartialPoller(
    private val schedule: (Runnable) -> Unit, private val remove: (Runnable) -> Unit,
    private val read: () -> String?, private val changed: (String) -> Unit
) : Runnable {
    constructor(main: Handler, read: () -> String?, changed: (String) -> Unit) :
        this({ main.postDelayed(it, INTERVAL_MS) }, { main.removeCallbacks(it) }, read, changed)

    @Volatile private var stopped = false
    private var last = ""

    init { schedule(this) }

    override fun run() {
        if (stopped) return
        val text = read()
        // The worker can finish while the native read is in progress. Order the
        // UI post with stop(), without holding this lock across the native call.
        synchronized(this) {
            if (stopped) return
            if (text != null && text != last) {
                last = text
                changed(text)
            }
            if (!stopped) schedule(this)
        }
    }

    @Synchronized fun stop() {
        stopped = true
        remove(this)
    }

    private companion object { const val INTERVAL_MS = 120L }
}
