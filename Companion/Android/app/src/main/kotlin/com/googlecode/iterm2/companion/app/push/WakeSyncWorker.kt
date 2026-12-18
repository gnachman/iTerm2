package com.googlecode.iterm2.companion.app.push

import android.content.Context
import android.content.pm.ServiceInfo
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.CoroutineWorker
import androidx.work.ForegroundInfo
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import com.googlecode.iterm2.companion.app.BuddyApplication
import com.googlecode.iterm2.companion.app.R

/**
 * Answers a wakeup push. A push may be what started the process, and the broadcast that
 * delivered it is over once it returns; running the sync as expedited work keeps the process
 * from being frozen or killed partway through.
 */
class WakeSyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        (applicationContext as BuddyApplication).model.pushController.wake(inputData.getString(NONCE_KEY))
        return Result.success()
    }

    /** Only used below Android 12, where expedited work runs as a foreground service. */
    override suspend fun getForegroundInfo(): ForegroundInfo {
        val manager = NotificationManagerCompat.from(applicationContext)
        manager.createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL, NotificationManagerCompat.IMPORTANCE_MIN)
                .setName(applicationContext.getString(R.string.notification_channel_sync))
                .build(),
        )
        val notification = NotificationCompat.Builder(applicationContext, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(applicationContext.getString(R.string.notification_syncing))
            .setSilent(true)
            .build()
        return ForegroundInfo(FOREGROUND_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
    }

    companion object {
        private const val NONCE_KEY = "nonce"
        private const val CHANNEL = "sync"
        private const val FOREGROUND_ID = 2

        fun enqueue(context: Context, sealedNonce: String?) {
            val request = OneTimeWorkRequestBuilder<WakeSyncWorker>()
                .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
                .setInputData(workDataOf(NONCE_KEY to sealedNonce))
                .build()
            WorkManager.getInstance(context).enqueue(request)
        }
    }
}
