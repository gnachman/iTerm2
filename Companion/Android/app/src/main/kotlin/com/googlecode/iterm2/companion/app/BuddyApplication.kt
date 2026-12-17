package com.googlecode.iterm2.companion.app

import android.app.Application
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.app.model.AppModel
import java.io.File

class BuddyApplication : Application() {
    /** One model for the process, so a recreated activity keeps its connection. */
    lateinit var model: AppModel
        private set

    override fun onCreate() {
        super.onCreate()
        // Logs used to sit directly in filesDir; they would otherwise stay there forever.
        listOf("buddy.log", "buddy.log.1").forEach { File(filesDir, it).delete() }
        BuddyLog.install(File(filesDir, "logs"))
        model = AppModel(this)
        // Here rather than in the activity, which would register it again on every recreation.
        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) = model.enterForeground()
            override fun onStop(owner: LifecycleOwner) = model.enterBackground()
        })
    }
}
