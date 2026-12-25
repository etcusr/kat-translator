package org.openoffline.translator.android.packages

/** Resume only an exact previously approved, genuinely interrupted partial.
 * Never grant permission from a setting alone or retry a user-paused/error transfer. */
internal object ApprovedTransferResume {
    private const val validMillis=24L*60*60*1000
    data class Approval(val identity:String,val bytes:Long,val grantedAt:Long) {
        fun encode()="$identity|$bytes|$grantedAt"
        companion object {
            fun parse(value:String?):Approval? = try {
                value?.split('|')?.takeIf{it.size==3}?.let{Approval(it[0],it[1].toLong(),it[2].toLong())}
            } catch(_:Exception){null}
        }
    }
    fun mayResume(approval:Approval?,identity:String,bytes:Long,phase:PackagePhase,now:Long):Boolean =
        approval!=null && approval.identity==identity && approval.bytes==bytes && bytes>0 &&
            approval.grantedAt>0 && now>=approval.grantedAt && now-approval.grantedAt<=validMillis && phase==PackagePhase.PAUSED
    /** Complete verified-size partials may install offline; remaining network bytes only on
     * known unmetered Wi-Fi/wired. Previous cellular approval is never reused. */
    fun networkPermits(remaining:Long,network:DownloadNetworkState)=
        remaining==0L || network.canDownload(false)
}
