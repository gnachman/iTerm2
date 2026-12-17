@file:UseSerializers(UuidSerializer::class, Base64ByteArraySerializer::class)

package com.googlecode.iterm2.companion.wire

import com.googlecode.iterm2.companion.core.wire.Base64ByteArraySerializer
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject

// Port of the Codable parts of sources/AITerm/LLM.swift (Swift's `LLM` namespace).

/** LLM.Role. */
@Serializable
enum class LlmRole {
    @SerialName("user") USER,
    @SerialName("assistant") ASSISTANT,
    @SerialName("system") SYSTEM,
    @SerialName("function") FUNCTION,
}

/** LLM.FunctionCall. Every field is optional because streaming omits them. */
@Serializable
data class LlmFunctionCall(
    val name: String? = null,
    val arguments: String? = null,
    val id: String? = null,
    val thoughtSignature: String? = null,
)

/** LLM.ReasoningItem. */
@Serializable
data class LlmReasoningItem(
    val id: String,
    val encryptedContent: String? = null,
    val summary: List<String>? = null,
)

/** LLM.Message.FunctionCallID. */
@Serializable
data class LlmFunctionCallID(val callID: String, val itemID: String)

/** LLM.Message.StatusUpdate. */
@Serializable(with = LlmStatusUpdate.Serializer::class)
sealed interface LlmStatusUpdate {
    @Serializable @SerialName("webSearchStarted")
    data object WebSearchStarted : LlmStatusUpdate

    @Serializable @SerialName("webSearchFinished")
    data class WebSearchFinished(@SerialName("_0") val query: String? = null) : LlmStatusUpdate

    @Serializable @SerialName("codeInterpreterStarted")
    data object CodeInterpreterStarted : LlmStatusUpdate

    @Serializable @SerialName("codeInterpreterFinished")
    data object CodeInterpreterFinished : LlmStatusUpdate

    @Serializable @SerialName("reasoningSummaryUpdate")
    data class ReasoningSummaryUpdate(@SerialName("_0") val text: String) : LlmStatusUpdate

    @Serializable @SerialName("multipart")
    data class Multipart(@SerialName("_0") val parts: List<LlmStatusUpdate>) : LlmStatusUpdate

    object Serializer : SwiftEnumSerializer<LlmStatusUpdate>("LLM.Message.StatusUpdate", {
        case<WebSearchStarted>()
        case<WebSearchFinished>()
        case<CodeInterpreterStarted>()
        case<CodeInterpreterFinished>()
        case<ReasoningSummaryUpdate>()
        case<Multipart>()
    })
}

/** LLM.Message.Attachment. */
@Serializable
data class LlmAttachment(
    val inline: Boolean,
    /** For example ci_xxx for code interpreter. */
    val id: String,
    val type: Type,
) {
    @Serializable
    class File(
        val name: String,
        val content: ByteArray,
        val mimeType: String,
        val localPath: String? = null,
    )

    /** LLM.Message.Attachment.AttachmentType. */
    @Serializable(with = Type.Serializer::class)
    sealed interface Type {
        @Serializable @SerialName("code")
        data class Code(@SerialName("_0") val text: String) : Type

        @Serializable @SerialName("statusUpdate")
        data class StatusUpdate(@SerialName("_0") val update: LlmStatusUpdate) : Type

        @Serializable @SerialName("file")
        data class FileAttachment(@SerialName("_0") val file: File) : Type

        @Serializable @SerialName("fileID")
        data class FileID(val id: String, val name: String) : Type

        object Serializer : SwiftEnumSerializer<Type>("LLM.Message.Attachment.AttachmentType", {
            case<Code>()
            case<StatusUpdate>()
            case<FileAttachment>()
            case<FileID>()
        })
    }
}

/** LLM.Message.Body. */
@Serializable(with = LlmBody.Serializer::class)
sealed interface LlmBody {
    @Serializable @SerialName("uninitialized")
    data object Uninitialized : LlmBody

    @Serializable @SerialName("text")
    data class Text(@SerialName("_0") val text: String) : LlmBody

    @Serializable @SerialName("functionCall")
    data class FunctionCall(
        @SerialName("_0") val call: LlmFunctionCall,
        val id: LlmFunctionCallID? = null,
    ) : LlmBody

    @Serializable @SerialName("functionOutput")
    data class FunctionOutput(
        val name: String,
        val output: String,
        val id: LlmFunctionCallID? = null,
    ) : LlmBody

    @Serializable @SerialName("attachment")
    data class Attachment(@SerialName("_0") val attachment: LlmAttachment) : LlmBody

    @Serializable @SerialName("multipart")
    data class Multipart(@SerialName("_0") val parts: List<LlmBody>) : LlmBody

    object Serializer : SwiftEnumSerializer<LlmBody>("LLM.Message.Body", {
        case<Uninitialized>()
        case<Text>()
        case<FunctionCall>()
        case<FunctionOutput>()
        case<Attachment>()
        case<Multipart>()
    })
}

/**
 * LLM.Message. Swift encodes role (if any), body, reasoningContent and
 * reasoningItems, and never encodes responseID. It decodes responseID only
 * alongside a body; a legacy object without a body is converted from its
 * content, function_name and function_call keys.
 */
@Serializable(with = LlmMessage.Serializer::class)
data class LlmMessage(
    val role: LlmRole? = LlmRole.USER,
    val body: LlmBody,
    val reasoningContent: String? = null,
    val reasoningItems: List<LlmReasoningItem>? = null,
    /** Decoded but never encoded, as in Swift. */
    val responseID: String? = null,
) {
    object Serializer : KSerializer<LlmMessage> {
        override val descriptor: SerialDescriptor = buildClassSerialDescriptor("LLM.Message")

        override fun serialize(encoder: Encoder, value: LlmMessage) {
            val enc = encoder.asJson()
            val json = enc.json
            enc.encodeJsonElement(buildJsonObject {
                value.role?.let { put("role", json.encodeToJsonElement(LlmRole.serializer(), it)) }
                put("body", json.encodeToJsonElement(LlmBody.Serializer, value.body))
                value.reasoningContent?.let { put("reasoningContent", json.encodeToJsonElement(String.serializer(), it)) }
                value.reasoningItems?.let {
                    put("reasoningItems", json.encodeToJsonElement(ListSerializer(LlmReasoningItem.serializer()), it))
                }
            })
        }

        override fun deserialize(decoder: Decoder): LlmMessage {
            val dec = decoder.asJson()
            val json = dec.json
            val obj: JsonObject = dec.decodeJsonElement().asObject("LLM.Message")
            fun <T> opt(key: String, s: KSerializer<T>): T? =
                obj[key]?.takeIf { it !is JsonNull }?.let { json.decodeFromJsonElement(s, it) }

            val responseID = opt("responseID", String.serializer())
            val role = opt("role", LlmRole.serializer())
            val reasoning = opt("reasoningContent", String.serializer())
            val reasoningItems = opt("reasoningItems", ListSerializer(LlmReasoningItem.serializer()))
            val body = opt("body", LlmBody.Serializer)
            if (body != null) {
                return LlmMessage(role, body, reasoning, reasoningItems, responseID)
            }
            // Legacy code path.
            val content = opt("content", String.serializer())
            val functionName = opt("function_name", String.serializer())
            val functionCall = opt("function_call", LlmFunctionCall.serializer())
            val legacyBody = when {
                functionName != null && content != null -> LlmBody.FunctionOutput(functionName, content, null)
                functionCall != null -> LlmBody.FunctionCall(functionCall, null)
                content != null -> LlmBody.Text(content)
                else -> LlmBody.Uninitialized
            }
            return LlmMessage(role, legacyBody, reasoning, reasoningItems, responseID = null)
        }
    }
}

