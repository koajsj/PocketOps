package dev.pocketops.candidate

/** One process-wide writer, even if Android recreates the activity during I/O. */
internal class ProfileExport private constructor() {
    enum class Result { NOT_CREATED, UNKNOWN, VERIFIED }

    @Volatile
    var finished = false
        private set
    private var creationStarted = false

    // Race the timeout against permission to enter createDocument. Never hold
    // this monitor during provider I/O, including the create call itself.
    @Synchronized
    fun beginCreation(): Boolean {
        if (finished) return false
        creationStarted = true
        return true
    }

    @Synchronized
    fun finish(verified: Boolean = false): Result? {
        if (finished) return null
        finished = true
        return when {
            verified -> Result.VERIFIED
            creationStarted -> Result.UNKNOWN
            else -> Result.NOT_CREATED
        }
    }

    // Only the main thread starts and releases writers. A timeout ends the
    // method call, but cannot release a writer blocked inside the provider.
    fun workerReturned(verified: Boolean): Result? {
        check(active === this)
        active = null
        return finish(verified)
    }

    companion object {
        private var active: ProfileExport? = null
        val busy: Boolean get() = active != null

        fun start(): ProfileExport? {
            if (busy) return null
            return ProfileExport().also { active = it }
        }
    }
}
