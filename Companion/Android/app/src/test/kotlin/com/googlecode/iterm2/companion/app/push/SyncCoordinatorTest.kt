package com.googlecode.iterm2.companion.app.push

import com.googlecode.iterm2.companion.wire.CompanionSyncItem
import com.googlecode.iterm2.companion.wire.CompanionSyncMessageItem
import com.googlecode.iterm2.companion.wire.HostMessage
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.UUID

class SyncCoordinatorTest {
    private class MapBacking : WatermarkBacking {
        val values = HashMap<String, Long>()
        override fun get(key: String) = values[key]
        override fun set(key: String, value: Long) {
            values[key] = value
        }
        override fun removeAll(prefix: String) {
            values.keys.removeAll { it.startsWith(prefix) }
        }
    }

    private val backing = MapBacking()
    private val watermarks = WatermarkStore(backing)
    private val asked = mutableListOf<Triple<Long, Long, Int>>()

    private fun message(chat: String, seq: Long) =
        CompanionSyncItem.Message(CompanionSyncMessageItem(chat, "Chat $chat", UUID.randomUUID(), "agent", "body $seq", seq))

    private fun reply(vararg items: CompanionSyncItem, maxSeq: Long, reset: Boolean = false) =
        HostMessage.SyncSince(items.toList(), maxSeq, 0, messageReset = reset, alertReset = false, truncated = false)

    private fun coordinator(reply: HostMessage.SyncSince) = SyncCoordinator(watermarks, { m, a, l ->
        asked += Triple(m, a, l)
        reply
    })

    @Test
    fun theFirstSyncAsksForOneItemAndLaterOnesForMore() = runBlocking {
        val first = coordinator(reply(message("A", 5), maxSeq = 5))
        first.commit(first.run())
        val second = coordinator(reply(maxSeq = 5))
        second.commit(second.run())
        assertEquals(listOf(Triple(-1L, 0L, 1), Triple(5L, 0L, 20)), asked)
    }

    @Test
    fun aMessageAlreadySeenIsNotShownAgain() = runBlocking {
        watermarks.setFloor(WatermarkStore.Floor.MESSAGE, 3)
        watermarks.set("A", 6)
        val outcome = coordinator(reply(message("A", 6), message("A", 7), maxSeq = 7)).run()
        val shown = (outcome.decision as SyncCoordinator.Decision.Content).items.map { (it as SyncCoordinator.Item.Message).body }
        assertEquals(listOf("body 7"), shown)
    }

    /** iOS's worked example: chat A read in the app (subscribing advances its watermark), then a wakeup. */
    @Test
    fun aChatReadInTheAppIsNotNotifiedAgain() = runBlocking {
        watermarks.setFloor(WatermarkStore.Floor.MESSAGE, 3)
        // What subscribing to A in the app does, through PushController.chatRead.
        watermarks.advance("A", 8)
        val outcome = coordinator(reply(message("A", 7), message("A", 8), message("B", 9), maxSeq = 9)).run()
        val shown = (outcome.decision as SyncCoordinator.Decision.Content).items.map { (it as SyncCoordinator.Item.Message).chatID }
        assertEquals(listOf("B"), shown)
    }

    @Test
    fun nothingNewIsSilent() = runBlocking {
        watermarks.setFloor(WatermarkStore.Floor.MESSAGE, 3)
        watermarks.set("A", 9)
        assertEquals(SyncCoordinator.Decision.Silent, coordinator(reply(message("A", 9), maxSeq = 9)).run().decision)
    }

    @Test
    fun aFailedFetchLeavesTheFloorsAlone() = runBlocking {
        watermarks.setFloor(WatermarkStore.Floor.MESSAGE, 3)
        val c = SyncCoordinator(watermarks, { _, _, _ -> throw java.io.IOException("offline") })
        val outcome = c.run()
        c.commit(outcome)
        assertEquals(SyncCoordinator.Decision.Fallback, outcome.decision)
        assertEquals(3L, watermarks.floor(WatermarkStore.Floor.MESSAGE))
    }

    @Test
    fun aResetStartsTheChatsOverInTheNewNumbering() = runBlocking {
        watermarks.setFloor(WatermarkStore.Floor.MESSAGE, 100)
        watermarks.set("A", 100)
        watermarks.set("B", 50)
        val c = coordinator(reply(message("A", 2), maxSeq = 2, reset = true))
        val outcome = c.run()
        // Shown despite being below the old watermark: the Mac's numbering restarted.
        assertEquals(1, (outcome.decision as SyncCoordinator.Decision.Content).items.size)
        c.commit(outcome)
        assertEquals(2L, watermarks.watermark("A"))
        assertEquals(null, watermarks.watermark("B"))
        assertEquals(2L, watermarks.floor(WatermarkStore.Floor.MESSAGE))
    }
}
