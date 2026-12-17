package com.googlecode.iterm2.companion.wire

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonPrimitive

// Port of the Codable parts of sources/AITerm/RemoteCommand.swift.

/**
 * A remote command the LLM wants to run. `.classic` encodes as a bare
 * RemoteCommand; `.external` encodes as an ExternalRemoteCommand whose "kind"
 * is "external", which is how the decoder tells them apart.
 */
@Serializable(with = RemoteCommandPayload.Serializer::class)
sealed interface RemoteCommandPayload {
    data class Classic(val command: RemoteCommand) : RemoteCommandPayload
    data class External(val command: ExternalRemoteCommand) : RemoteCommandPayload

    object Serializer : KSerializer<RemoteCommandPayload> {
        override val descriptor: SerialDescriptor = buildClassSerialDescriptor("RemoteCommandPayload")

        override fun serialize(encoder: Encoder, value: RemoteCommandPayload) {
            when (value) {
                is Classic -> encoder.encodeSerializableValue(RemoteCommand.serializer(), value.command)
                is External -> encoder.encodeSerializableValue(ExternalRemoteCommand.serializer(), value.command)
            }
        }

        override fun deserialize(decoder: Decoder): RemoteCommandPayload {
            val dec = decoder.asJson()
            val element = dec.decodeJsonElement()
            val kind = (element as? kotlinx.serialization.json.JsonObject)?.get("kind") as? JsonPrimitive
            return if (kind != null && kind.isString && kind.content == "external") {
                External(dec.json.decodeFromJsonElement(ExternalRemoteCommand.serializer(), element))
            } else {
                Classic(dec.json.decodeFromJsonElement(RemoteCommand.serializer(), element))
            }
        }
    }
}

/** Any other stack's tool call (today: orchestration mode). Args travel as opaque JSON. */
@Serializable
data class ExternalRemoteCommand(
    val llmMessage: LlmMessage,
    val name: String,
    val argsJSON: String,
    val markdownDescription: String,
    /** Always "external". */
    val kind: String = "external",
)

/** Session-bound mode's typed remote command. */
@Serializable
data class RemoteCommand(
    val llmMessage: LlmMessage,
    val content: Content,
) {
    /**
     * RemoteCommand.Content. Each Swift case carries one argument struct, which
     * the JSON nests under "_0"; the Kotlin case lists that struct's fields.
     */
    @Serializable(with = Content.Serializer::class)
    sealed interface Content {
        @Serializable @SerialName("isAtPrompt") data object IsAtPrompt : Content
        @Serializable @SerialName("executeCommand") data class ExecuteCommand(val command: String) : Content
        @Serializable @SerialName("getLastExitStatus") data object GetLastExitStatus : Content
        @Serializable @SerialName("getCommandHistory") data class GetCommandHistory(val limit: Int) : Content
        @Serializable @SerialName("getLastCommand") data object GetLastCommand : Content
        @Serializable @SerialName("getCommandBeforeCursor") data object GetCommandBeforeCursor : Content
        @Serializable @SerialName("searchCommandHistory") data class SearchCommandHistory(val query: String) : Content
        @Serializable @SerialName("getCommandOutput") data class GetCommandOutput(val id: String) : Content
        @Serializable @SerialName("getScreenContents") data class GetScreenContents(val lines: Int) : Content
        @Serializable @SerialName("getTerminalSize") data object GetTerminalSize : Content
        @Serializable @SerialName("getShellType") data object GetShellType : Content
        @Serializable @SerialName("detectSSHSession") data object DetectSSHSession : Content
        @Serializable @SerialName("getRemoteHostname") data object GetRemoteHostname : Content
        @Serializable @SerialName("getUserIdentity") data object GetUserIdentity : Content
        @Serializable @SerialName("getCurrentDirectory") data object GetCurrentDirectory : Content
        @Serializable @SerialName("setClipboard") data class SetClipboard(val text: String) : Content
        @Serializable @SerialName("insertTextAtCursor") data class InsertTextAtCursor(val text: String) : Content
        @Serializable @SerialName("deleteCurrentLine") data object DeleteCurrentLine : Content
        @Serializable @SerialName("getManPage") data class GetManPage(val cmd: String) : Content
        @Serializable @SerialName("createFile") data class CreateFile(val filename: String, val content: String) : Content
        @Serializable @SerialName("searchBrowser") data class SearchBrowser(val query: String) : Content
        @Serializable @SerialName("loadURL") data class LoadURL(val url: String) : Content
        @Serializable @SerialName("webSearch") data class WebSearch(val query: String) : Content
        @Serializable @SerialName("getURL") data object GetURL : Content
        @Serializable @SerialName("readWebPage")
        data class ReadWebPage(val startingLineNumber: Int, val numberOfLines: Int) : Content
        @Serializable @SerialName("restartSession") data object RestartSession : Content

        object Serializer : SwiftEnumSerializer<Content>("RemoteCommand.Content", {
            wrapped<IsAtPrompt>()
            wrapped<ExecuteCommand>()
            wrapped<GetLastExitStatus>()
            wrapped<GetCommandHistory>()
            wrapped<GetLastCommand>()
            wrapped<GetCommandBeforeCursor>()
            wrapped<SearchCommandHistory>()
            wrapped<GetCommandOutput>()
            wrapped<GetScreenContents>()
            wrapped<GetTerminalSize>()
            wrapped<GetShellType>()
            wrapped<DetectSSHSession>()
            wrapped<GetRemoteHostname>()
            wrapped<GetUserIdentity>()
            wrapped<GetCurrentDirectory>()
            wrapped<SetClipboard>()
            wrapped<InsertTextAtCursor>()
            wrapped<DeleteCurrentLine>()
            wrapped<GetManPage>()
            wrapped<CreateFile>()
            wrapped<SearchBrowser>()
            wrapped<LoadURL>()
            wrapped<WebSearch>()
            wrapped<GetURL>()
            wrapped<ReadWebPage>()
            wrapped<RestartSession>()
        })
    }

    /**
     * RemoteCommand.Content.PermissionCategory. Encodes its raw value. Decoding
     * also accepts the legacy names “View History” and “Type for You”.
     */
    @Serializable(with = PermissionCategory.Serializer::class)
    enum class PermissionCategory(val rawValue: String) {
        CHECK_TERMINAL_STATE("Check Terminal State"),
        RUN_COMMANDS("Run Commands"),
        VIEW_CONTENTS("View Contents"),
        WRITE_TO_CLIPBOARD("Write to the Clipboard"),
        CONTROL_TERMINAL("Control Terminal"),
        VIEW_MANPAGES("View Manpages"),
        WRITE_TO_FILESYSTEM("Write to the File System"),
        ACT_IN_WEB_BROWSER("Act in Web Browser"),
        ;

        object Serializer : KSerializer<PermissionCategory> {
            override val descriptor = PrimitiveSerialDescriptor("PermissionCategory", PrimitiveKind.STRING)

            override fun serialize(encoder: Encoder, value: PermissionCategory) = encoder.encodeString(value.rawValue)

            override fun deserialize(decoder: Decoder): PermissionCategory =
                when (val raw = decoder.decodeString()) {
                    "View History" -> VIEW_CONTENTS
                    "Type for You" -> CONTROL_TERMINAL
                    else -> entries.firstOrNull { it.rawValue == raw }
                        ?: throw SerializationException("Unknown permission category $raw")
                }
        }
    }
}
