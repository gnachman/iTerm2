package com.googlecode.iterm2.companion.app.connection

import android.content.Context
import androidx.core.content.edit
import com.googlecode.iterm2.companion.relay.ShardMapVersionFloorStore

/** Persists the highest shard-map version adopted per resolver, never lowering it. */
class PrefsFloorStore(context: Context) : ShardMapVersionFloorStore {
    private val prefs = context.getSharedPreferences("shard-map-floors", Context.MODE_PRIVATE)

    @Synchronized
    override fun floor(resolverURL: String): Long? =
        if (prefs.contains(resolverURL)) prefs.getLong(resolverURL, 0) else null

    @Synchronized
    override fun setFloor(version: Long, resolverURL: String) {
        val current = floor(resolverURL)
        if (current == null || version > current) {
            prefs.edit { putLong(resolverURL, version) }
        }
    }
}
