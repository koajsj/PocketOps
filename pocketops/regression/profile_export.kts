// Run with ProfileExport.kt prepended. No Android framework or provider needed.
run {
    val beforeCreate = checkNotNull(ProfileExport.start())
    check(beforeCreate.finish() == ProfileExport.Result.NOT_CREATED)
    check(!beforeCreate.beginCreation())
    check(ProfileExport.start() == null)
    check(beforeCreate.workerReturned(false) == null)

    val stalled = checkNotNull(ProfileExport.start())
    check(stalled.beginCreation())
    check(stalled.finish() == ProfileExport.Result.UNKNOWN)
    check(stalled.finish() == null)
    check(ProfileExport.start() == null)
    check(stalled.workerReturned(true) == null)

    val mismatch = checkNotNull(ProfileExport.start())
    check(mismatch.beginCreation())
    check(mismatch.workerReturned(false) == ProfileExport.Result.UNKNOWN)

    val verified = checkNotNull(ProfileExport.start())
    check(verified.beginCreation())
    check(verified.workerReturned(true) == ProfileExport.Result.VERIFIED)
    check(verified.finish() == null)
    check(!ProfileExport.busy)
}
