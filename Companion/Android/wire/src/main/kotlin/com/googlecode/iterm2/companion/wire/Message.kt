@file:UseSerializers(UuidSerializer::class, Base64ByteArraySerializer::class)

package com.googlecode.iterm2.companion.wire

import com.googlecode.iterm2.companion.core.wire.Base64ByteArraySerializer
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import java.util.UUID

// Port of the Codable parts of sources/AITerm/Message.swift.

@Serializable
enum class Participant {
    @SerialName("user") USER,
    @SerialName("agent") AGENT,
}

/**
 * The agent-turn lifecycle signal. A value this build does not know decodes as
 * [UNKNOWN_FUTURE] instead of failing, as in Swift.
 */
@Serializable(with = TurnEvent.Serializer::class)
enum class TurnEvent(val rawValue: String) {
    STARTED("started"),
    ENDED("ended"),
    UNKNOWN_FUTURE("unknownFuture"),
    ;

    object Serializer : KSerializer<TurnEvent> {
        override val descriptor = PrimitiveSerialDescriptor("TurnEvent", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: TurnEvent) = encoder.encodeString(value.rawValue)

        override fun deserialize(decoder: Decoder): TurnEvent {
            val raw = decoder.decodeString()
            return entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN_FUTURE
        }
    }
}

/** A watcher event (Swift's top-level StatusUpdate), carried by Message.Content.watcherEvent. */
@Serializable
data class StatusUpdate(
    val watcherID: String,
    val workgroupID: String,
    val workgroupName: String,
    val roleID: String,
    val roleName: String,
    val reason: Reason,
    /** The state name for stateReached; empty for the other reasons. */
    val stateReached: String,
    val timestamp: WireDate,
    val detail: String,
    val pushed: Boolean? = null,
    val screenLastChanged: String? = null,
) {
    @Serializable
    enum class Reason {
        @SerialName("stateReached") STATE_REACHED,
        @SerialName("conditionMet") CONDITION_MET,
        @SerialName("timerFired") TIMER_FIRED,
        @SerialName("watcherDropped") WATCHER_DROPPED,
        @SerialName("watchTimedOut") WATCH_TIMED_OUT,
    }
}

/**
 * Client-local message content. An action this build does not know makes the
 * enclosing Message's content decode as [Message.Content.Unsupported].
 */
@Serializable(with = ClientLocal.Serializer::class)
data class ClientLocal(val action: Action) {
    @Serializable(with = Action.Serializer::class)
    sealed interface Action {
        @Serializable @SerialName("pickingSession")
        data object PickingSession : Action

        @Serializable @SerialName("executingCommand")
        data class ExecutingCommand(@SerialName("_0") val command: RemoteCommand) : Action

        @Serializable @SerialName("notice")
        data class Notice(@SerialName("_0") val text: String) : Action

        @Serializable @SerialName("streamingChanged")
        data class StreamingChanged(@SerialName("_0") val state: StreamingState) : Action

        @Serializable @SerialName("offerLink")
        data class OfferLink(val terminal: Boolean, val guid: String, val name: String? = null) : Action

        @Serializable @SerialName("offerOrchestration")
        data object OfferOrchestration : Action

        @Serializable @SerialName("permissions")
        data class Permissions(val terminal: Boolean, val guid: String) : Action

        @Serializable @SerialName("workgroupPermissionRequest")
        data class WorkgroupPermissionRequest(
            val requestID: String,
            val workgroupID: String,
            val workgroupName: String,
            val summary: String,
        ) : Action

        @Serializable @SerialName("enableOrchestrationRequest")
        data class EnableOrchestrationRequest(val requestID: String) : Action

        @Serializable @SerialName("orchestrationPermissionGranted")
        data class OrchestrationPermissionGranted(val scope: String, val name: String) : Action

        @Serializable
        enum class StreamingState {
            @SerialName("stopped") STOPPED,
            @SerialName("active") ACTIVE,
            @SerialName("stoppedAutomatically") STOPPED_AUTOMATICALLY,
        }

        object Serializer : SwiftEnumSerializer<Action>("ClientLocal.Action", {
            case<PickingSession>()
            case<ExecutingCommand>()
            case<Notice>()
            case<StreamingChanged>()
            case<OfferLink>()
            case<OfferOrchestration>()
            case<Permissions>()
            case<WorkgroupPermissionRequest>()
            case<EnableOrchestrationRequest>()
            case<OrchestrationPermissionGranted>()
        })
    }

    object Serializer : KSerializer<ClientLocal> {
        @Serializable
        private class Surrogate(val action: JsonElement)

        override val descriptor: SerialDescriptor = buildClassSerialDescriptor("ClientLocal")

        override fun serialize(encoder: Encoder, value: ClientLocal) {
            val enc = encoder.asJson()
            enc.encodeSerializableValue(
                Surrogate.serializer(),
                Surrogate(enc.json.encodeToJsonElement(Action.Serializer, value.action)),
            )
        }

        override fun deserialize(decoder: Decoder): ClientLocal {
            val dec = decoder.asJson()
            val surrogate = dec.decodeSerializableValue(Surrogate.serializer())
            return ClientLocal(
                dec.json.decodeForwardCompatible(Action.Serializer, surrogate.action, Action.Serializer.knownNames),
            )
        }
    }
}

@Serializable(with = UserCommand.Serializer::class)
sealed interface UserCommand {
    @Serializable @SerialName("stop")
    data object Stop : UserCommand

    @Serializable @SerialName("workgroupPermissionResponse")
    data class WorkgroupPermissionResponse(val requestID: String, val approved: Boolean) : UserCommand

    @Serializable @SerialName("enableOrchestrationResponse")
    data class EnableOrchestrationResponse(val requestID: String, val approved: Boolean) : UserCommand

    @Serializable @SerialName("revokeOrchestrationPermission")
    data class RevokeOrchestrationPermission(val scope: String) : UserCommand

    object Serializer : SwiftEnumSerializer<UserCommand>("UserCommand", {
        case<Stop>()
        case<WorkgroupPermissionResponse>()
        case<EnableOrchestrationResponse>()
        case<RevokeOrchestrationPermission>()
    })
}

@Serializable
enum class AIReasoningEffort {
    @SerialName("none") NONE,
    @SerialName("minimal") MINIMAL,
    @SerialName("low") LOW,
    @SerialName("medium") MEDIUM,
    @SerialName("high") HIGH,
    @SerialName("xhigh") XHIGH,
}

@Serializable
enum class AIServiceTier {
    @SerialName("auto") AUTO,
    @SerialName("default") DEFAULT,
    @SerialName("flex") FLEX,
    @SerialName("priority") PRIORITY,
}

/** AIError from iTermAIError.swift. */
@Serializable
data class AIError(
    val message: String,
    val type: ErrorType,
) {
    /** iTermAIError.ErrorType, an Int raw-value enum. */
    @Serializable(with = ErrorType.Serializer::class)
    enum class ErrorType(val rawValue: Int) {
        GENERIC(0),
        REQUEST_TOO_LARGE(1),
        ;

        object Serializer : IntRawEnumSerializer<ErrorType>("iTermAIError.ErrorType", entries.toTypedArray(), { it.rawValue })
    }
}

/**
 * Swift's Result<String, AIError> as Result+iTerm.swift encodes it:
 * {"success": value} or {"failure": error}.
 */
@Serializable(with = CommandResult.Serializer::class)
sealed interface CommandResult {
    data class Success(val value: String) : CommandResult
    data class Failure(val error: AIError) : CommandResult

    object Serializer : KSerializer<CommandResult> {
        override val descriptor: SerialDescriptor = buildClassSerialDescriptor("Result")

        override fun serialize(encoder: Encoder, value: CommandResult) {
            val enc = encoder.asJson()
            val json = enc.json
            enc.encodeJsonElement(
                when (value) {
                    is Success -> JsonObject(mapOf("success" to json.encodeToJsonElement(String.serializer(), value.value)))
                    is Failure -> JsonObject(mapOf("failure" to json.encodeToJsonElement(AIError.serializer(), value.error)))
                },
            )
        }

        override fun deserialize(decoder: Decoder): CommandResult {
            val dec = decoder.asJson()
            val obj = dec.decodeJsonElement().asObject("Result")
            obj["success"]?.let {
                return Success(dec.json.decodeFromJsonElement(String.serializer(), it))
            }
            obj["failure"]?.let { return Failure(dec.json.decodeFromJsonElement(AIError.serializer(), it)) }
            throw kotlinx.serialization.SerializationException("Expected either a success or failure key")
        }
    }
}

/**
 * TerminalCommand. An aborted command (null exitCode) encodes an exit code of 0
 * plus "aborted": true, which older builds ignore.
 */
@Serializable(with = TerminalCommand.Serializer::class)
data class TerminalCommand(
    val username: String? = null,
    val hostname: String? = null,
    val directory: String? = null,
    val command: String,
    val output: String,
    /** Null when the command was aborted rather than exiting. */
    val exitCode: Int?,
    /** A URL string, as Swift's JSONEncoder writes URL. */
    val url: String,
) {
    object Serializer : KSerializer<TerminalCommand> {
        @Serializable
        private class Surrogate(
            val username: String? = null,
            val hostname: String? = null,
            val directory: String? = null,
            val command: String,
            val output: String,
            val exitCode: Int? = null,
            val aborted: Boolean? = null,
            val url: String,
        )

        override val descriptor: SerialDescriptor = buildClassSerialDescriptor("TerminalCommand")

        override fun serialize(encoder: Encoder, value: TerminalCommand) =
            encoder.encodeSerializableValue(
                Surrogate.serializer(),
                Surrogate(
                    value.username, value.hostname, value.directory, value.command, value.output,
                    exitCode = value.exitCode ?: 0,
                    aborted = if (value.exitCode == null) true else null,
                    url = value.url,
                ),
            )

        override fun deserialize(decoder: Decoder): TerminalCommand {
            val s = decoder.decodeSerializableValue(Surrogate.serializer())
            val aborted = s.aborted ?: false
            return TerminalCommand(
                s.username, s.hostname, s.directory, s.command, s.output,
                exitCode = if (aborted) null else s.exitCode,
                url = s.url,
            )
        }
    }
}

/**
 * The Mac's iTermCodableLocatedString: {"string": ..., "gridCoords": ...}. Like
 * the iOS stand-in, this keeps the raw JSON so it re-encodes losslessly and
 * exposes only the text.
 */
@Serializable(with = LocatedString.Serializer::class)
data class LocatedString(val raw: JsonElement) {
    val string: String
        get() = ((raw as? JsonObject)?.get("string") as? kotlinx.serialization.json.JsonPrimitive)
            ?.takeIf { it.isString }?.content ?: ""

    object Serializer : KSerializer<LocatedString> {
        override val descriptor: SerialDescriptor = JsonElement.serializer().descriptor
        override fun serialize(encoder: Encoder, value: LocatedString) = encoder.asJson().encodeJsonElement(value.raw)
        override fun deserialize(decoder: Decoder) = LocatedString(decoder.asJson().decodeJsonElement())
    }
}

/** AIExplanationRequest. */
@Serializable
data class AIExplanationRequest(
    val command: String? = null,
    val truncated: Boolean,
    val originalString: LocatedString,
    val question: String,
    val subjectMatter: String,
    val url: String? = null,
    val context: Context,
    /** An XML property list holding Swift's userInfo dictionary, kept as bytes. */
    @SerialName("_boxedUserInfo") val boxedUserInfo: ByteArray? = null,
) {
    @Serializable
    data class Context(val sessionID: String, val baseOffset: Long)
}

@Serializable
data class Annotation(
    val line: Int,
    val utf16OffsetInLine: Int,
    val utf16Length: Int,
    val note: String,
    val annotatedText: String,
)

@Serializable
data class ExplanationResponse(
    val rawResponse: String,
    val unparsed: String,
    val annotations: List<Annotation>,
    val mainResponse: String? = null,
    val request: AIExplanationRequest,
) {
    @Serializable
    data class Update(
        val annotations: List<Annotation>,
        val mainResponse: String? = null,
        val messageID: UUID? = null,
        val final: Boolean,
    )
}

/**
 * A chat message (Swift's Message). Content this build does not know decodes as
 * [Content.Unsupported]; a known content case with a malformed body throws.
 */
@Serializable(with = Message.Serializer::class)
data class Message(
    val chatID: String,
    val author: Participant,
    val content: Content,
    val sentDate: WireDate,
    val uniqueID: UUID,
    /** A responseID, not a uniqueID. */
    val inResponseTo: String? = null,
    val responseID: String? = null,
    val agentReasoning: String? = null,
    val configuration: Configuration? = null,
    val firstBlobRef: String? = null,
) {
    /** Present only in user-sent messages. */
    @Serializable
    data class Configuration(
        val hostedWebSearchEnabled: Boolean,
        val vectorStoreIDs: List<String>,
        val model: String? = null,
        val shouldThink: Boolean,
        val reasoningEffort: AIReasoningEffort? = null,
        val serviceTier: AIServiceTier? = null,
    )

    @Serializable(with = Subpart.Serializer::class)
    sealed interface Subpart {
        @Serializable @SerialName("plainText")
        data class PlainText(@SerialName("_0") val text: String) : Subpart

        @Serializable @SerialName("markdown")
        data class Markdown(@SerialName("_0") val text: String) : Subpart

        @Serializable @SerialName("attachment")
        data class Attachment(@SerialName("_0") val attachment: LlmAttachment) : Subpart

        /** Extra context in user-sent messages. */
        @Serializable @SerialName("context")
        data class Context(@SerialName("_0") val text: String) : Subpart

        object Serializer : SwiftEnumSerializer<Subpart>("Message.Subpart", {
            case<PlainText>()
            case<Markdown>()
            case<Attachment>()
            case<Context>()
        })
    }

    @Serializable(with = Content.Serializer::class)
    sealed interface Content {
        @Serializable @SerialName("plainText")
        data class PlainText(@SerialName("_0") val text: String, val context: String? = null) : Content

        @Serializable @SerialName("markdown")
        data class Markdown(@SerialName("_0") val text: String) : Content

        @Serializable @SerialName("explanationRequest")
        data class ExplanationRequest(val request: AIExplanationRequest) : Content

        @Serializable @SerialName("explanationResponse")
        data class ExplanationResponse(
            @SerialName("_0") val response: com.googlecode.iterm2.companion.wire.ExplanationResponse,
            @SerialName("_1") val update: com.googlecode.iterm2.companion.wire.ExplanationResponse.Update? = null,
            val markdown: String,
        ) : Content

        @Serializable @SerialName("remoteCommandRequest")
        data class RemoteCommandRequest(
            @SerialName("_0") val payload: RemoteCommandPayload,
            val safe: Boolean? = null,
        ) : Content

        @Serializable @SerialName("watcherEvent")
        data class WatcherEvent(@SerialName("_0") val update: StatusUpdate) : Content

        /** Output or error, the request message's unique ID, the function name, and the call ID. */
        @Serializable @SerialName("remoteCommandResponse")
        data class RemoteCommandResponse(
            @SerialName("_0") val result: CommandResult,
            @SerialName("_1") val messageUniqueID: UUID,
            @SerialName("_2") val functionName: String,
            @SerialName("_3") val functionCallID: LlmFunctionCallID? = null,
        ) : Content

        /** Carries the original message that needs a session. */
        @Serializable @SerialName("selectSessionRequest")
        data class SelectSessionRequest(@SerialName("_0") val message: Message, val terminal: Boolean) : Content

        @Serializable @SerialName("clientLocal")
        data class ClientLocal(@SerialName("_0") val clientLocal: com.googlecode.iterm2.companion.wire.ClientLocal) : Content

        @Serializable @SerialName("renameChat")
        data class RenameChat(@SerialName("_0") val title: String) : Content

        /** A streaming delta. */
        @Serializable @SerialName("append")
        data class Append(val string: String, val uuid: UUID) : Content

        @Serializable @SerialName("appendAttachment")
        data class AppendAttachment(val attachment: LlmAttachment, val uuid: UUID) : Content

        /** End of a streaming response. */
        @Serializable @SerialName("commit")
        data class Commit(@SerialName("_0") val uuid: UUID) : Content

        @Serializable @SerialName("userCommand")
        data class UserCommand(@SerialName("_0") val command: com.googlecode.iterm2.companion.wire.UserCommand) : Content

        /** Swift encodes a Set as an array in no particular order. */
        @Serializable @SerialName("setPermissions")
        data class SetPermissions(@SerialName("_0") val categories: Set<RemoteCommand.PermissionCategory>) : Content

        @Serializable @SerialName("vectorStoreCreated")
        data class VectorStoreCreated(val id: String) : Content

        @Serializable @SerialName("terminalCommand")
        data class TerminalCommand(@SerialName("_0") val command: com.googlecode.iterm2.companion.wire.TerminalCommand) : Content

        @Serializable @SerialName("multipart")
        data class Multipart(@SerialName("_0") val subparts: List<Subpart>, val vectorStoreID: String? = null) : Content

        /** A message type this build does not understand (a newer peer sent it). */
        @Serializable @SerialName("unsupported")
        data object Unsupported : Content

        object Serializer : SwiftEnumSerializer<Content>("Message.Content", {
            case<PlainText>()
            case<Markdown>()
            case<ExplanationRequest>()
            case<ExplanationResponse>()
            case<RemoteCommandRequest>()
            case<WatcherEvent>()
            case<RemoteCommandResponse>()
            case<SelectSessionRequest>()
            case<ClientLocal>()
            case<RenameChat>()
            case<Append>()
            case<AppendAttachment>()
            case<Commit>()
            case<UserCommand>()
            case<SetPermissions>()
            case<VectorStoreCreated>()
            case<TerminalCommand>()
            case<Multipart>()
            case<Unsupported>()
        })
    }

    object Serializer : KSerializer<Message> {
        @Serializable
        private class Surrogate(
            val chatID: String,
            val author: Participant,
            val content: JsonElement,
            val sentDate: WireDate,
            val uniqueID: UUID,
            val inResponseTo: String? = null,
            val responseID: String? = null,
            val agentReasoning: String? = null,
            val configuration: Configuration? = null,
            val firstBlobRef: String? = null,
        )

        override val descriptor: SerialDescriptor = buildClassSerialDescriptor("Message")

        override fun serialize(encoder: Encoder, value: Message) {
            val enc = encoder.asJson()
            enc.encodeSerializableValue(
                Surrogate.serializer(),
                Surrogate(
                    value.chatID, value.author,
                    enc.json.encodeToJsonElement(Content.Serializer, value.content),
                    value.sentDate, value.uniqueID, value.inResponseTo, value.responseID,
                    value.agentReasoning, value.configuration, value.firstBlobRef,
                ),
            )
        }

        override fun deserialize(decoder: Decoder): Message {
            val dec = decoder.asJson()
            val s = dec.decodeSerializableValue(Surrogate.serializer())
            val content = try {
                dec.json.decodeForwardCompatible(Content.Serializer, s.content, Content.Serializer.knownNames)
            } catch (_: ForwardCompatibilityException) {
                // An unknown case, top-level or a ClientLocal action nested in a
                // known content, degrades to the placeholder.
                Content.Unsupported
            }
            return Message(
                s.chatID, s.author, content, s.sentDate, s.uniqueID, s.inResponseTo, s.responseID,
                s.agentReasoning, s.configuration, s.firstBlobRef,
            )
        }
    }
}
