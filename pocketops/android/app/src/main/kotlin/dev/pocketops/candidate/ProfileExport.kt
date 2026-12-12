package dev.pocketops.candidate

import android.os.SystemClock

/** One process-wide writer, even if Android recreates the activity during I/O. */
internal class ProfileExport private constructor(private val deadline: Long) {
    enum class Result { NOT_CREATED, UNKNOWN, VERIFIED }

    @Volatile
    var finished = false
        private set
    private var creationStarted = false
    // Handler timeouts can be delayed by a busy main thread or device sleep.
    val stopped: Boolean get() = finished || SystemClock.elapsedRealtime() >= deadline

    // Race the timeout against permission to enter createDocument. Never hold
    // this monitor during provider I/O, including the create call itself.
    @Synchronized
    fun beginCreation(): Boolean {
        if (stopped) return false
        creationStarted = true
        return true
    }

    @Synchronized
    fun finish(verified: Boolean = false): Result? {
        if (finished) return null
        val result = when {
            !creationStarted -> Result.NOT_CREATED
            verified && !stopped -> Result.VERIFIED
            else -> Result.UNKNOWN
        }
        finished = true
        return result
    }

    // Only the main thread starts and releases writers. A timeout ends the
    // method call, but cannot release a writer blocked inside the provider.
    fun releaseWriter(verified: Boolean): Result? {
        if (active !== this) return null
        val result = finish(verified)
        active = null
        return result
    }

    companion object {
        private var active: ProfileExport? = null
        val busy: Boolean get() = active != null

        fun start(timeoutMillis: Long): ProfileExport? {
            if (busy) return null
            return ProfileExport(SystemClock.elapsedRealtime() + timeoutMillis).also { active = it }
        }
    }
}
