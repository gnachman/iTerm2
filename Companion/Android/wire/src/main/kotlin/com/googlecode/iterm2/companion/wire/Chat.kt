@file:UseSerializers(UuidSerializer::class, Base64ByteArraySerializer::class)

package com.googlecode.iterm2.companion.wire

import com.googlecode.iterm2.companion.core.wire.Base64ByteArraySerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers

// Port of sources/AITerm/Chat.swift and the Codable parts of
// sources/ClaudeCode/Orchestration/WorkgroupWatcher.swift.

/** A chat as the Mac stores it. Every non-optional field is required on decode, as in Swift. */
@Serializable
data class Chat(
    val id: String,
    val title: String,
    val creationDate: WireDate,
    val lastModifiedDate: WireDate,
    /** True for an orchestrator chat; false for a session-bound chat. */
    val orchestrationEnabled: Boolean,
    val terminalSessionGuid: String? = null,
    val browserSessionGuid: String? = null,
    val permissions: String,
    val vectorStore: String? = null,
    val modelName: String? = null,
    /** An iTermAIVendor raw value. */
    val modelVendor: Int? = null,
    /** An iTermAIAPI raw value. */
    val blobProtocol: Int? = null,
    val claimedScopes: List<String>,
    val watchers: List<WorkgroupWatcher>,
    /** A small square PNG for the chat list. */
    val icon: ByteArray? = null,
)

@Serializable
enum class SessionState {
    @SerialName("idle") IDLE,
    @SerialName("working") WORKING,
    @SerialName("waiting") WAITING,
    @SerialName("unknown") UNKNOWN,
}

@Serializable
enum class WatchMode {
    @SerialName("tabStatus") TAB_STATUS,
    @SerialName("screenPoll") SCREEN_POLL,
    @SerialName("timer") TIMER,
}

@Serializable
data class TmuxPaneIdentity(val tmuxSessionGUID: String, val pane: Int)

@Serializable
data class WorkgroupWatcher(
    val watcherID: String,
    val sessionGUID: String,
    val workgroupID: String,
    val workgroupName: String,
    val roleID: String,
    val roleName: String,
    val targetState: SessionState? = null,
    val registeredAt: WireDate,
    val mode: WatchMode? = null,
    val condition: String? = null,
    val notifyUser: Boolean? = null,
    val fireDate: WireDate? = null,
    val note: String? = null,
    val screenReadConsented: Boolean? = null,
    val tmuxPane: TmuxPaneIdentity? = null,
)
