package org.openoffline.translator.android

import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/** Hand the decoded recording to the UI owner before inference/history may consume it.
 * A queued callback that missed its request's cancellation or timeout cannot commit later. */
internal object AudioImportCommit {
    fun apply(post:(Runnable)->Boolean,cancelled:()->Boolean,current:()->Boolean,nowMillis:()->Long,
              maxWaitMillis:Long=5000L,pollMillis:Long=100L,commit:()->Unit):Boolean {
        require(maxWaitMillis in 1..60_000L && pollMillis in 1..maxWaitMillis)
        if(cancelled())return false
        val task=FutureTask<Boolean> {
            if(cancelled() || !current())false else {commit();true}
        }
        if(!post(task)){task.cancel(false);return false}
        val started=nowMillis()
        try {
            while(true) {
                try {return task.get(pollMillis,TimeUnit.MILLISECONDS)}
                catch(e:TimeoutException) {
                    if(cancelled())return false
                    if(nowMillis()-started>=maxWaitMillis)throw e
                }
            }
        } finally {task.cancel(false)}
    }
}
