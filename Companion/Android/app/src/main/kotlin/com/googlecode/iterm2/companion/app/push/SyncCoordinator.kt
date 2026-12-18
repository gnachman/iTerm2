package com.googlecode.iterm2.companion.app.push

import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.wire.CompanionSyncItem
import com.googlecode.iterm2.companion.wire.HostMessage
import java.util.UUID
import kotlin.coroutines.cancellation.CancellationException

/** Where watermarks are kept; a SharedPreferences file in the app, a map in tests. */
interface WatermarkBacking {
    fun get(key: String): Long?
    fun set(key: String, value: Long)
    fun removeAll(prefix: String)
}

/**
 * Port of WatermarkStore: the newest sequence number seen per chat, which keeps a message
 * from being notified twice, and the floors the next syncSince starts from.
 */
class WatermarkStore(private val backing: WatermarkBacking) {
    enum class Floor(val key: String) { MESSAGE("syncFloor.message"), ALERT("syncFloor.alert") }

    fun floor(kind: Floor): Long? = backing.get(kind.key)

    fun advanceFloor(kind: Floor, to: Long) {
        val existing = backing.get(kind.key)
        if (existing == null || to > existing) backing.set(kind.key, to)
    }

    fun setFloor(kind: Floor, to: Long) = backing.set(kind.key, to)

    fun watermark(chat: String): Long? = backing.get(PREFIX + chat)

    fun advance(chat: String, to: Long) {
        val existing = backing.get(PREFIX + chat)
        if (existing == null || to > existing) backing.set(PREFIX + chat, to)
    }

    fun set(chat: String, to: Long) = backing.set(PREFIX + chat, to)

    fun reset() {
        backing.removeAll(PREFIX)
        backing.removeAll("syncFloor.")
    }

    fun resetChatWatermarks() = backing.removeAll(PREFIX)

    private companion object {
        const val PREFIX = "watermark."
    }
}

/**
 * Port of SyncFetchCoordinator: asks the Mac for what's new since the floors, decides what
 * to show, and, once it's shown, records how far it got. The first sync after pairing asks
 * for one item only, so pairing doesn't replay a chat's whole history as notifications.
 */
class SyncCoordinator(
    private val watermarks: WatermarkStore,
    private val fetch: suspend (messageSeq: Long, alertSeq: Long, limit: Int) -> HostMessage.SyncSince,
    private val normalLimit: Int = 20,
    private val firstRunLimit: Int = 1,
) {
    sealed interface Item {
        data class Message(val chatID: String, val chatName: String, val uniqueID: UUID, val body: String) : Item
        data class Alert(val alertID: UUID, val threadKey: String, val title: String, val body: String) : Item

        /** Something this version can't show; one notice stands for all of them. */
        data object Placeholder : Item
    }

    sealed interface Decision {
        data class Content(val items: List<Item>, val truncated: Boolean) : Decision

        /** Nothing new to show: everything was seen already. */
        data object Silent : Decision

        /** Couldn't reach the Mac: show a generic notice and leave the floors where they are. */
        data object Fallback : Decision
    }

    class Outcome internal constructor(
        val decision: Decision,
        internal val perChat: Map<String, Long>,
        internal val messageFloor: Pair<Long, Boolean>?,
        internal val alertFloor: Pair<Long, Boolean>?,
        internal val resetChats: Boolean,
    )

    suspend fun run(): Outcome {
        val messageFloor = watermarks.floor(WatermarkStore.Floor.MESSAGE)
        val alertFloor = watermarks.floor(WatermarkStore.Floor.ALERT)
        val limit = if (messageFloor == null) firstRunLimit else normalLimit
        return try {
            decide(fetch(messageFloor ?: -1, alertFloor ?: 0, limit))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            BuddyLog.log("Sync fetch failed ($e); showing the fallback")
            fallback()
        }
    }

    fun fallback() = Outcome(Decision.Fallback, emptyMap(), null, null, false)

    private fun decide(reply: HostMessage.SyncSince): Outcome {
        val items = ArrayList<Item>()
        val perChat = HashMap<String, Long>()
        for (item in reply.items) {
            when (item) {
                is CompanionSyncItem.Message -> {
                    val m = item.item
                    val seen = !reply.messageReset && (watermarks.watermark(m.chatID)?.let { m.seq <= it } ?: false)
                    perChat[m.chatID] = maxOf(perChat[m.chatID] ?: Long.MIN_VALUE, m.seq)
                    if (!seen) items += Item.Message(m.chatID, m.chatName, m.uniqueID, m.body)
                }
                is CompanionSyncItem.Alert -> {
                    val a = item.item
                    items += Item.Alert(a.alertID, a.threadKey, a.title, a.body)
                }
                CompanionSyncItem.Unsupported -> if (Item.Placeholder !in items) items += Item.Placeholder
            }
        }
        BuddyLog.log(
            "Sync: ${reply.items.size} item(s), showing ${items.size}; maxMessageSeq=${reply.maxMessageSeq} " +
                "maxAlertSeq=${reply.maxAlertSeq} messageReset=${reply.messageReset} alertReset=${reply.alertReset} truncated=${reply.truncated}",
        )
        val decision = if (items.isEmpty()) Decision.Silent else Decision.Content(items, reply.truncated)
        return Outcome(decision, perChat, reply.maxMessageSeq to reply.messageReset, reply.maxAlertSeq to reply.alertReset, reply.messageReset)
    }

    /** Records how far [outcome] got. Called only once what it decided has been shown. */
    fun commit(outcome: Outcome) {
        if (outcome.resetChats) watermarks.resetChatWatermarks()
        for ((chat, seq) in outcome.perChat) {
            if (outcome.resetChats) watermarks.set(chat, seq) else watermarks.advance(chat, seq)
        }
        outcome.messageFloor?.let { (value, reset) ->
            if (reset) watermarks.setFloor(WatermarkStore.Floor.MESSAGE, value) else watermarks.advanceFloor(WatermarkStore.Floor.MESSAGE, value)
        }
        outcome.alertFloor?.let { (value, reset) ->
            if (reset) watermarks.setFloor(WatermarkStore.Floor.ALERT, value) else watermarks.advanceFloor(WatermarkStore.Floor.ALERT, value)
        }
    }
}
