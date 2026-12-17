package com.googlecode.iterm2.companion.app.model

import android.app.Application
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.connection.CompanionClient
import com.googlecode.iterm2.companion.app.connection.CompanionErrorException
import com.googlecode.iterm2.companion.app.connection.CompanionSession
import com.googlecode.iterm2.companion.app.connection.PairingEstablisher
import com.googlecode.iterm2.companion.app.connection.PrefsFloorStore
import com.googlecode.iterm2.companion.app.connection.AttestationRequiredException
import com.googlecode.iterm2.companion.app.connection.PairingDeclinedException
import com.googlecode.iterm2.companion.app.connection.withMacDeadline
import com.googlecode.iterm2.companion.app.session.KeyframeThrottle
import com.googlecode.iterm2.companion.app.identity.AndroidKeyAttestation
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.app.identity.PhoneIdentity
import com.googlecode.iterm2.companion.app.identity.SecureStore
import com.googlecode.iterm2.companion.app.identity.UnreadableSecretException
import com.googlecode.iterm2.companion.app.ui.screens.PairingUiState
import com.googlecode.iterm2.companion.app.ui.screens.UpgradeSide
import com.googlecode.iterm2.companion.core.pairing.PairingCode
import com.googlecode.iterm2.companion.core.transport.CompanionLog
import com.googlecode.iterm2.companion.core.transport.TransportException
import com.googlecode.iterm2.companion.media.CompanionMediaFrame
import com.googlecode.iterm2.companion.relay.RelayHttpException
import com.googlecode.iterm2.companion.relay.RelayReconnectBackoff
import com.googlecode.iterm2.companion.relay.RelayRoomDeleter
import com.googlecode.iterm2.companion.relay.RelayVerifierRegistration
import com.googlecode.iterm2.companion.relay.ShardHostResolver
import com.googlecode.iterm2.companion.relay.withDeadline
import com.googlecode.iterm2.companion.wire.CompanionChatListEntry
import com.googlecode.iterm2.companion.wire.CompanionKeyEvent
import com.googlecode.iterm2.companion.wire.CompanionMacStatus
import com.googlecode.iterm2.companion.wire.CompanionNewChatMode
import com.googlecode.iterm2.companion.wire.CompanionProtocolVersion
import com.googlecode.iterm2.companion.wire.CompanionRemoteCommandDecision
import com.googlecode.iterm2.companion.wire.CompanionSessionSummary
import com.googlecode.iterm2.companion.wire.CompanionSessionTree
import com.googlecode.iterm2.companion.wire.CompanionStreamCodec
import com.googlecode.iterm2.companion.wire.CompanionStreamConfig
import com.googlecode.iterm2.companion.wire.CompanionStreamEndReason
import com.googlecode.iterm2.companion.wire.CompanionStreamParams
import com.googlecode.iterm2.companion.wire.HostMessage
import com.googlecode.iterm2.companion.wire.Message
import com.googlecode.iterm2.companion.wire.Participant
import com.googlecode.iterm2.companion.wire.WireDate
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.withContext
import java.util.UUID

/**
 * The app's state and its connection to the Mac. A slimmed port of AppModel.swift
 * for the Android MVP: pairing, reconnecting, chats, and one live session stream.
 * State is Compose snapshot state, written on the main thread.
 */
class AppModel(private val app: Application) {
    sealed interface Phase {
        data object Launch : Phase
        data object Scanning : Phase
        data object Pairing : Phase
        data object Home : Phase
        data class NeedsUpgrade(val side: UpgradeSide) : Phase
    }

    enum class Tab { CHATS, SESSIONS }

    sealed interface Destination {
        data class Conversation(val chatID: String) : Destination
        data class Session(val guid: String, val title: String) : Destination
    }

    /** The live stream the session view shows. */
    data class StreamState(
        val guid: String,
        val streamID: UInt?,
        /** Numbers each start request, so only the latest one's reply is taken. */
        val startToken: Int = 0,
        /** Stopped while the app is in the background; restarted when it returns. */
        val paused: Boolean = false,
        val config: CompanionStreamConfig? = null,
        val ended: CompanionStreamEndReason? = null,
        val error: String? = null,
    )

    private val main = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** Where the receive loop runs: off the main thread, since media frames arrive there. */
    private val io = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val identity = PhoneIdentity(SecureStore(app))
    private val keyAttestation = AndroidKeyAttestation(app)
    private val establisher = PairingEstablisher(identity, PrefsFloorStore(app), keyAttestation)
    private val backoff = RelayReconnectBackoff()
    private var backgroundDisconnect: Job? = null
    /** In the background for longer than [BACKGROUND_GRACE_MILLIS]: no connection should stay up. */
    private var backgroundGraceExpired = false
    private var backgroundedAt: Long? = null
    /** A launch reconnect was stopped in the background; [enterForeground] starts it again. */
    private var reconnectOnForeground = false

    var phase: Phase by mutableStateOf(Phase.Launch)
        private set
    var pairing by mutableStateOf(PairingUiState())
        private set
    var tab by mutableStateOf(Tab.CHATS)
    var path by mutableStateOf<List<Destination>>(emptyList())
        private set
    var showSettings by mutableStateOf(false)

    var chats by mutableStateOf<List<CompanionChatListEntry>>(emptyList())
        private set
    var sessions by mutableStateOf<List<CompanionSessionSummary>>(emptyList())
        private set
    var aiAvailable by mutableStateOf(true)
        private set
    var macRevision by mutableIntStateOf(0)
        private set
    /** The Mac's modal alerts and this phone's answers to them. */
    val macAlerts = MacAlertTracker()
    private var livenessProbe: Job? = null
    var isReconnecting by mutableStateOf(false)
        private set
    var reconnectStatus by mutableStateOf<String?>(null)
        private set
    var refreshError by mutableStateOf<String?>(null)
        private set

    var openChatID by mutableStateOf<String?>(null)
        private set
    var messages by mutableStateOf<List<Message>>(emptyList())
        private set
    var isLoadingConversation by mutableStateOf(false)
        private set
    var conversationError by mutableStateOf<String?>(null)
        private set
    private var typingChats by mutableStateOf<Set<String>>(emptySet())

    /** Messages this phone sent that never reached the Mac. */
    var failedMessageIDs by mutableStateOf<Set<UUID>>(emptySet())
        private set
    val isAgentTyping: Boolean get() = openChatID?.let { it in typingChats } ?: false

    var stream by mutableStateOf<StreamState?>(null)
        private set
    private val earlyStreamConfigs = EarlyStreamConfigs()
    private val missingConfigKeyframes = KeyframeThrottle()

    /** Receives media frames for the active stream, on the receive thread. */
    @Volatile
    var mediaSink: ((CompanionMediaFrame) -> Unit)? = null

    /** Written on main; read on the receive thread for media and acks. */
    @Volatile
    private var client: CompanionClient? = null
    private var streamStartCount = 0
    private var launchHandled = false
    private var pairingJob: Job? = null
    private var reconnectJob: Job? = null
    private var activeCode: PairingCode? = null
    private var activeIsReconnect = false

    var hasStoredPairing by mutableStateOf(identity.pairingCode() != null)
        private set

    /** A pairing link opened from outside the app, waiting for the user to accept it. */
    var pendingExternalCode by mutableStateOf<PairingCode?>(null)
        private set

    /** A message about an external link that needs no decision, such as one for the Mac already paired. */
    var externalLinkNotice by mutableStateOf<String?>(null)
        private set
    val keyInputSupported: Boolean get() = macRevision >= CompanionProtocolVersion.KEY_INPUT_REVISION

    init {
        CompanionLog.handler = { BuddyLog.log(it) }
    }

    // region Launch and pairing

    /** Reconnects to the stored pairing once per process, when the app first appears. */
    fun handleFirstLaunch() {
        if (launchHandled) return
        launchHandled = true
        handleLaunch()
    }

    fun handleLaunch() {
        if (phase != Phase.Launch || pairingJob != null) return
        val code = identity.pairingCode() ?: return
        BuddyLog.log("Reconnecting to stored pairing (pid ${code.pairingID})")
        pair(code, isReconnect = true)
    }

    fun beginScanning() {
        phase = Phase.Scanning
    }

    fun cancelToLaunch() {
        phase = Phase.Launch
    }

    /**
     * Handles a scanned or pasted pairing link. Returns an error message to show,
     * "" for a malformed code that should be ignored quietly, or null when pairing started.
     */
    fun handleScannedCode(text: String, quietOnMalformed: Boolean): String? {
        val code = try {
            PairingCode.parse(text.trim())
        } catch (e: PairingCode.ParseError) {
            return if (quietOnMalformed) "" else app.getString(R.string.scan_not_a_pairing_code)
        }
        if (identity.pairingCode()?.pairingID == code.pairingID) {
            return app.getString(R.string.scan_used_code)
        }
        pair(code, isReconnect = false)
        return null
    }

    /**
     * An iterm2://pair link opened from outside the app. Any web page can open
     * one, and pairing replaces the current pairing, so nothing happens until
     * the user accepts it, as on iOS.
     */
    fun handleExternalLink(text: String) {
        if (phase == Phase.Pairing && !activeIsReconnect) return
        val code = try {
            PairingCode.parse(text.trim())
        } catch (e: PairingCode.ParseError) {
            BuddyLog.log("Ignoring a malformed pairing link")
            return
        }
        if (identity.pairingCode()?.pairingID == code.pairingID) {
            // Already paired with this Mac: nothing to do, and nothing to put at risk.
            externalLinkNotice = app.getString(R.string.external_pair_already_paired)
            return
        }
        pendingExternalCode = code
    }

    fun dismissExternalLinkNotice() {
        externalLinkNotice = null
    }

    /**
     * The server host to show when confirming [code], in punycode so a Unicode
     * lookalike is visible, or null when the link names none.
     */
    fun relayHostForConfirmation(code: PairingCode): String? {
        val host = code.serverHost ?: return null
        // Punycode, so a lookalike internationalized name shows as what it is.
        return runCatching { java.net.IDN.toASCII(host) }.getOrDefault(host)
    }

    fun acceptExternalLink() {
        val code = pendingExternalCode ?: return
        pendingExternalCode = null
        pair(code, isReconnect = false)
    }

    fun declineExternalLink() {
        pendingExternalCode = null
    }

    fun pair(code: PairingCode, isReconnect: Boolean) {
        if (!isReconnect && pairingJob != null && activeCode?.pairingID == code.pairingID) {
            BuddyLog.log("Pairing already in progress for pid ${code.pairingID}; ignoring duplicate")
            return
        }
        BuddyLog.log("Pairing started (pid ${code.pairingID}, reconnect: $isReconnect)")
        // Whatever was connecting before, to this pairing or an old one, stops here.
        stopReconnecting()
        if (!isReconnect) resetForFreshPairing()
        activeCode = code
        activeIsReconnect = isReconnect
        phase = Phase.Pairing
        pairing = PairingUiState(
            isReconnect = isReconnect,
            status = app.getString(if (isReconnect) R.string.status_reconnecting else R.string.status_searching),
            startedAtMillis = System.currentTimeMillis(),
            relayHostToShow = customRelayHost(code),
        )
        pairingJob?.cancel()
        pairingJob = main.launch {
            connectWithRetries(
                code,
                retry = isReconnect,
                onFailure = { attempt, e, willRetry ->
                    pairing = if (willRetry) {
                        pairing.copy(
                            status = app.getString(R.string.status_retrying, attempt + 1),
                            reconnectProblem = app.getString(R.string.reconnect_problem),
                            reconnectProblemDetails = e.toString(),
                        )
                    } else {
                        pairing.copy(error = userMessage(e), errorDetails = e.toString(), sasCode = null)
                    }
                },
            ) {
                establish(code, isReconnect)
                // The Mac has accepted and pinned this phone, so keep the pairing even if an upgrade must come first.
                identity.storePairingCode(code)
                hasStoredPairing = true
                // From here on, trying again means reconnecting: a fresh pairing would throw away the pinned key.
                activeIsReconnect = true
                pairing = pairing.copy(status = app.getString(R.string.status_loading_chats), reconnectProblem = null)
                if (negotiate()) {
                    refreshLists()
                    ensureStillConnected()
                    enterHome()
                }
            }
            pairing = pairing.copy(startedAtMillis = null)
            pairingJob = null
        }
    }

    /**
     * Runs [attempt] until it succeeds, waiting between tries. With [retry]
     * false, the first failure ends it. The pairing and reconnect loops share
     * this so they back off, time out, and resolve shards the same way.
     */
    private suspend fun connectWithRetries(
        code: PairingCode,
        retry: Boolean,
        initialError: Exception? = null,
        onFailure: (attempt: Int, Exception, willRetry: Boolean) -> Unit,
        attempt: suspend () -> Unit,
    ) {
        var count = 0
        var lastError = initialError
        while (true) {
            lastError?.let { if (count > 0 || it is TransportException.QuotaExceeded) delay(retryDelayMillis(it, count.coerceAtLeast(1), code)) }
            count += 1
            try {
                attempt()
                return
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                val willRetry = retry && !isPermanent(e)
                BuddyLog.log("Connection attempt $count failed: $e (will retry: $willRetry)")
                if (!willRetry) {
                    // Don't leave a half-set-up connection handling events behind the error.
                    dropClient()
                    onFailure(count, e, false)
                    return
                }
                onFailure(count, e, true)
                lastError = e
            }
        }
    }

    /**
     * The connection can die after an attempt's last reply but before the attempt finishes, and
     * [connectionLost] ignores a death while an attempt is running. Fail the attempt instead.
     */
    private fun ensureStillConnected() {
        if (client?.isOpen != true) throw TransportException.Closed()
    }

    fun retryPairing() {
        val code = activeCode ?: return beginScanning()
        pair(code, activeIsReconnect)
    }

    fun cancelPairing() {
        pairingJob?.cancel()
        pairingJob = null
        main.launch { dropClient() }
        phase = Phase.Launch
    }

    fun retryAfterUpgrade() {
        val stored = identity.pairingCode()
        if (stored != null) pair(stored, isReconnect = true) else beginScanning()
    }

    private fun customRelayHost(code: PairingCode): String? =
        relayHostForConfirmation(code)?.takeUnless { it.lowercase().let { h -> h == "iterm2.com" || h.endsWith(".iterm2.com") } }

    /** Failures that retrying cannot fix. */
    private fun isPermanent(e: Exception): Boolean =
        e is UnreadableSecretException || e is AttestationRequiredException || e is PairingDeclinedException

    private suspend fun retryDelayMillis(error: Exception, attempt: Int, code: PairingCode): Long {
        if (error is TransportException.Displaced) return DISPLACED_BACKOFF_MILLIS
        if (error is TransportException.QuotaExceeded) return QUOTA_BACKOFF_MILLIS
        // A stale map or a dead host: fetch a fresh map so the next attempt finds the owner.
        establisher.resolvedOrigin(code, forceFresh = true)
        return (backoff.delaySeconds(attempt) * 1000).toLong()
    }

    private fun userMessage(e: Exception): String =
        when (e) {
            is UnreadableSecretException -> app.getString(R.string.error_unreadable_keys)
            is AttestationRequiredException -> app.getString(R.string.error_attestation_required)
            is PairingDeclinedException -> app.getString(R.string.error_pairing_declined)
            is RelayHttpException.Http ->
                app.getString(if (e.status == 503) R.string.error_attestation_unavailable else R.string.error_relay)
            is TransportException.ReResolve -> app.getString(R.string.error_relay)
            is TransportException.ConnectionFailed -> e.message ?: app.getString(R.string.error_generic)
            is TransportException -> e.message ?: app.getString(R.string.error_generic)
            else -> app.getString(R.string.error_generic)
        }

    /** A fresh pairing starts from a clean slate, never inheriting the old room. */
    private fun resetForFreshPairing() {
        BuddyLog.log("Fresh pairing: clearing all previous key material")
        wipeAllKeyMaterial()
        clearPairedData()
    }

    /** Erases every piece of key material, as iOS does on unpair and re-pair. */
    private fun wipeAllKeyMaterial() {
        identity.deleteAll()
        try {
            keyAttestation.deleteAll()
        } catch (e: Exception) {
            BuddyLog.log("Couldn’t delete the attested relay keys: $e")
        }
        hasStoredPairing = false
    }

    private suspend fun establish(code: PairingCode, isReconnect: Boolean) {
        dropClient()
        val established = establisher.establish(
            code,
            requireConfirmation = !isReconnect,
            handshakeTimeoutMillis = if (isReconnect) {
                PairingEstablisher.RECONNECT_HANDSHAKE_TIMEOUT_MILLIS
            } else {
                PairingEstablisher.FIRST_PAIR_HANDSHAKE_TIMEOUT_MILLIS
            },
            onSas = { sas -> main.launch { pairing = pairing.copy(sasCode = sas) } },
            onStatus = { stage ->
                val status = app.getString(
                    when (stage) {
                        PairingEstablisher.Stage.SECURING -> R.string.status_securing
                        PairingEstablisher.Stage.AWAITING_CONFIRMATION -> R.string.status_awaiting_confirmation
                    },
                )
                main.launch { pairing = pairing.copy(status = status) }
            },
        )
        val newClient = CompanionClient(CompanionSession(established.channel))
        client = newClient
        newClient.start(
            io,
            onEvent = { event -> main.launch { if (client === newClient) handle(event) } },
            onClose = { error -> main.launch { if (client === newClient) connectionLost(error) } },
            onMedia = { frame -> if (client === newClient) mediaSink?.invoke(frame) },
        )
        lockRelayRoom(newClient, code, established.registrationToken)
    }

    /**
     * Couriers the room secret to the Mac, then registers the verifier once so
     * later joins must be signed. Best effort, like iOS: a failure retries on the
     * next connect.
     */
    private suspend fun lockRelayRoom(client: CompanionClient, code: PairingCode, registrationToken: String?) {
        val origin = establisher.resolvedOrigin(code) ?: return
        try {
            val secret = identity.roomSecret()
            macRequest("Room secret") { client.registerRoomSecret(secret) }
            BuddyLog.log("Relay room: Mac acked the room secret")
            when {
                establisher.verifierRegistered(code) -> BuddyLog.log("Relay room: verifier already registered")
                registrationToken == null -> BuddyLog.log("Relay room: no registration token; deferred")
                else -> {
                    val roomName = establisher.roomName(code)
                    // Proves the phone still holds the attested key; null on an open relay.
                    val assertion = try {
                        establisher.attestationClient(code)?.registerAssertion(roomName)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        BuddyLog.log("Relay room: no registration assertion: $e")
                        null
                    }
                    val outcome = RelayVerifierRegistration.register(secret, registrationToken, origin, roomName, assertion)
                    if (outcome.isRegistered) identity.storeRegisteredRoomName(establisher.roomName(code))
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            BuddyLog.log("Relay room lock deferred: $e")
        }
    }

    private suspend fun dropClient() {
        val old = client ?: return
        client = null
        applyMacStatus(CompanionMacStatus(), fromMac = false)
        // Not cancellable: an interrupted close would orphan the socket and leave its requests waiting.
        withContext(NonCancellable) { old.close() }
    }

    // endregion

    // region Home

    /**
     * The version handshake. Returns false, having shown the upgrade screen,
     * when the two sides cannot talk.
     */
    private suspend fun negotiate(): Boolean {
        val client = requireClient()
        val handshake = try {
            helloOrTimeout(client)
        } catch (e: CompanionErrorException) {
            BuddyLog.log("Version handshake rejected by the Mac (${e.error}); Mac must upgrade")
            needsUpgrade(UpgradeSide.MAC)
            return false
        } catch (_: HelloTimedOut) {
            BuddyLog.log("Version handshake timed out but the Mac answers pings; Mac must upgrade")
            needsUpgrade(UpgradeSide.MAC)
            return false
        }
        when (handshake.compatibility) {
            CompanionProtocolVersion.Compatibility.SELF_MUST_UPGRADE -> {
                needsUpgrade(UpgradeSide.PHONE)
                return false
            }
            CompanionProtocolVersion.Compatibility.PEER_MUST_UPGRADE -> {
                needsUpgrade(UpgradeSide.MAC)
                return false
            }
            CompanionProtocolVersion.Compatibility.COMPATIBLE -> Unit
        }
        applyHandshake(handshake)
        return true
    }

    private suspend fun needsUpgrade(side: UpgradeSide) {
        isReconnecting = false
        reconnectStatus = null
        phase = Phase.NeedsUpgrade(side)
        // Nothing can be done over this connection until one side upgrades.
        dropClient()
    }

    private fun enterHome() {
        if (phase != Phase.Home) {
            // Screens left behind belonged to an earlier connection; nothing is subscribed or streaming now.
            openChatID = null
            messages = emptyList()
            stream = null
            path = emptyList()
            tab = if (aiAvailable) Tab.CHATS else Tab.SESSIONS
        }
        phase = Phase.Home
        // Connected while in the background, after the grace period: don't stay connected there.
        if (backgroundGraceExpired) disconnectInBackground()
    }

    private class HelloTimedOut : Exception()

    /**
     * Races hello against a timeout. A Mac too old to know hello never answers it;
     * when a ping still gets through, the Mac must upgrade. A dead connection fails
     * the ping and takes the normal retry path.
     */
    private suspend fun helloOrTimeout(client: CompanionClient): CompanionClient.HandshakeResult {
        val hello = main.async { client.handshakeVersion() }
        val timer = main.async {
            delay(HELLO_TIMEOUT_MILLIS)
            withDeadline(PING_TIMEOUT_MILLIS, "Liveness check") { client.ping() }
            throw HelloTimedOut()
        }
        try {
            return select {
                hello.onAwait { it }
                timer.onAwait { throw HelloTimedOut() }
            }
        } finally {
            hello.cancel()
            timer.cancel()
        }
    }

    private fun applyHandshake(handshake: CompanionClient.HandshakeResult) {
        macRevision = handshake.peerRevision
        aiAvailable = handshake.aiAvailable
        applyMacStatus(handshake.macStatus ?: CompanionMacStatus())
        if (!aiAvailable && tab == Tab.CHATS) tab = Tab.SESSIONS
        BuddyLog.log("Version handshake: macRevision=$macRevision aiAvailable=$aiAvailable")
    }

    private suspend fun refreshLists() {
        val reply = macRequest("Chat list request") { requireClient().listChatsAndSessions() }
        BuddyLog.log("Received ${reply.chats.size} chat(s), ${reply.sessions.size} session(s)")
        chats = reply.chats
        sessions = reply.sessions
        refreshError = null
    }

    fun refreshHome() {
        main.launch {
            try {
                refreshLists()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                refreshError = userMessage(e)
            }
        }
    }

    fun push(destination: Destination) {
        path = path + destination
    }

    /** Pops the top screen, tearing down what it owned. */
    fun pop() {
        val top = path.lastOrNull() ?: return
        path = path.dropLast(1)
        when (top) {
            is Destination.Conversation -> closeConversation(top.chatID)
            is Destination.Session -> stopStream()
        }
    }

    fun createChat(onCreated: (String) -> Unit = {}) {
        main.launch {
            try {
                val c = requireClient()
                val entry = macRequest("Create chat") { c.createChat(app.getString(R.string.new_chat_title), CompanionNewChatMode.Orchestrator) }
                chats = listOf(entry) + chats.filter { it.chat.id != entry.chat.id }
                onCreated(entry.chat.id)
                push(Destination.Conversation(entry.chat.id))
                openConversation(entry.chat.id)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                refreshError = userMessage(e)
            }
        }
    }

    // endregion

    // region Conversation

    fun openConversation(chatID: String) {
        if (openChatID == chatID && messages.isNotEmpty()) return
        // Typing updates arrive only while subscribed, and the subscribe snapshot reports typing but never its end.
        typingChats = typingChats - chatID
        openChatID = chatID
        messages = emptyList()
        conversationError = null
        isLoadingConversation = true
        main.launch { loadConversation(chatID) }
    }

    private suspend fun loadConversation(chatID: String) {
        try {
            val history = macRequest("Conversation request") { requireClient().subscribe(chatID) }
            if (openChatID == chatID) {
                // Deliveries may have raced the history; apply them on top of it.
                val historyIDs = history.mapTo(HashSet()) { it.uniqueID }
                messages = (history + messages.filter { it.uniqueID !in historyIDs })
                    .fold(emptyList()) { acc, m -> Transcript.apply(m, acc, chatID) }
                failedMessageIDs = failedMessageIDs - historyIDs
                conversationError = null
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            BuddyLog.log("Subscribe to $chatID failed: $e")
            if (openChatID == chatID) conversationError = userMessage(e)
        } finally {
            if (openChatID == chatID) isLoadingConversation = false
        }
    }

    private fun closeConversation(chatID: String) {
        if (openChatID != chatID) return
        openChatID = null
        messages = emptyList()
        fire("Unsubscribe") { it.unsubscribe(chatID) }
    }

    fun send(text: String) {
        val trimmed = text.trim()
        val chatID = openChatID ?: return
        if (trimmed.isEmpty()) return
        val message = Message(
            chatID = chatID,
            author = Participant.USER,
            content = Message.Content.PlainText(trimmed),
            sentDate = WireDate.now(),
            uniqueID = UUID.randomUUID(),
        )
        messages = messages + message
        publish(message, chatID)
    }

    /** Sends a message that failed again. */
    fun resend(message: Message) {
        val chatID = openChatID ?: return
        if (message.uniqueID !in failedMessageIDs) return
        failedMessageIDs = failedMessageIDs - message.uniqueID
        publish(message, chatID)
    }

    private fun publish(message: Message, chatID: String) {
        main.launch {
            try {
                requireClient().publish(message, chatID)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                BuddyLog.log("Send failed: $e")
                failedMessageIDs = failedMessageIDs + message.uniqueID
            }
        }
    }

    /** Interactive messages already answered, so their buttons go away. */
    var respondedMessageIDs by mutableStateOf<Set<UUID>>(emptySet())
        private set

    fun respondRemoteCommand(request: Message, decision: CompanionRemoteCommandDecision) {
        val chatID = openChatID ?: return
        val c = client ?: return
        respondedMessageIDs = respondedMessageIDs + request.uniqueID
        main.launch {
            try {
                c.sendRemoteCommandDecision(chatID, request.uniqueID, decision)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                BuddyLog.log("Command decision failed: $e")
                respondedMessageIDs = respondedMessageIDs - request.uniqueID
            }
        }
    }

    fun chatTitle(chatID: String): String = chats.firstOrNull { it.chat.id == chatID }?.chat?.title.orEmpty()

    // endregion

    // region Live session

    fun openSession(guid: String, title: String) {
        push(Destination.Session(guid, title))
        startStream(guid)
    }

    private fun startStream(guid: String) {
        streamStartCount += 1
        val token = streamStartCount
        stream = StreamState(guid, streamID = null, startToken = token)
        earlyStreamConfigs.clear()
        missingConfigKeyframes.frameDecoded()
        val c = client ?: return
        main.launch {
            try {
                val started = macRequest("Start stream request") { c.startSessionStream(guid, STREAM_PARAMS) }
                BuddyLog.log("Stream ${started.streamID} started for $guid (${started.codec})")
                val current = stream
                if (current != null && current.startToken == token && !current.paused) {
                    stream = current.adopt(started.streamID, earlyStreamConfigs)
                } else {
                    // Superseded by a later start, a pause, or leaving the screen: nobody shows this one.
                    c.stopSessionStream(started.streamID)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                BuddyLog.log("Start stream failed: $e")
                if (stream?.startToken == token) stream = stream?.copy(error = userMessage(e))
            }
        }
    }

    private fun stopStream() {
        val s = stream ?: return
        stream = null
        val id = s.streamID ?: return
        fire("Stop stream") { it.stopSessionStream(id) }
    }

    /**
     * The app went to the background. Stop the stream so the Mac stops encoding and the relay stops
     * carrying it, and after a grace period drop the connection, which would otherwise ping and
     * retry for as long as the process lives. Returning to the foreground reconnects.
     */
    fun enterBackground() {
        backgroundedAt = SystemClock.elapsedRealtime()
        backgroundDisconnect?.cancel()
        backgroundDisconnect = main.launch {
            delay(BACKGROUND_GRACE_MILLIS)
            backgroundGraceExpired = true
            disconnectInBackground()
        }
        pauseStream()
    }

    /**
     * Drops the connection once the background grace period is over: a connected one, a reconnect
     * still retrying, or a launch reconnect still trying. A fresh pairing waiting for the user to
     * confirm the code on the Mac is left alone; it ends when the Mac answers, and [enterHome]
     * comes back here.
     */
    private fun disconnectInBackground() {
        when {
            phase == Phase.Home -> {
                BuddyLog.log("Disconnecting after ${BACKGROUND_GRACE_MILLIS / 1000} s in the background")
                stopReconnecting()
            }
            phase == Phase.Pairing && activeIsReconnect && pairingJob != null -> {
                BuddyLog.log("Pausing the reconnect while in the background")
                pairingJob?.cancel()
                pairingJob = null
                reconnectOnForeground = true
            }
            else -> return
        }
        main.launch { dropClient() }
    }

    private fun pauseStream() {
        val s = stream ?: return
        if (s.paused || s.ended != null) return
        BuddyLog.log("Pausing the live stream while in the background")
        stream = s.copy(streamID = null, config = null, paused = true)
        val id = s.streamID ?: return
        fire("Stop stream") { it.stopSessionStream(id) }
    }

    private fun resumePausedStream() {
        val s = stream ?: return
        if (s.paused) startStream(s.guid)
    }

    /** The decoder can't use the stream's configuration; say so rather than show black forever. Any thread. */
    fun streamUnusable(streamID: UInt) {
        main.launch {
            val s = stream ?: return@launch
            if (s.streamID == streamID) stream = s.copy(error = app.getString(R.string.stream_unusable))
        }
    }

    fun requestKeyframe() {
        val id = stream?.streamID ?: return
        fire("Keyframe request") { it.requestKeyframe(id) }
    }

    /**
     * A frame arrived for the current stream, which has no configuration: it was lost. A keyframe
     * request makes the Mac send it again, as iOS does. Called on the receive thread.
     */
    fun frameWithoutConfig(streamID: UInt) {
        main.launch {
            val s = stream ?: return@launch
            if (s.streamID != streamID || s.config != null) return@launch
            val now = SystemClock.elapsedRealtime()
            if (missingConfigKeyframes.delayBeforeRequest(now) > 0) return@launch
            missingConfigKeyframes.requestSent(now)
            BuddyLog.log("Stream $streamID has frames but no configuration; asking the Mac again")
            fire("Keyframe request") { it.requestKeyframe(streamID) }
        }
    }

    /** Flow-control feedback from the decoder; may be called from any thread. */
    fun ackStream(streamID: UInt, lastPTSMilliseconds: ULong, queueDepth: Int) {
        fire("Stream ack", io) { it.sendStreamAck(streamID, lastPTSMilliseconds, queueDepth) }
    }

    fun sendKey(event: CompanionKeyEvent) {
        val guid = stream?.guid ?: return
        fire("Send key") { it.sendKey(guid, event) }
    }

    fun scroll(up: Boolean, lines: Int) {
        val s = stream ?: return
        val id = s.streamID ?: return
        if (s.config?.scrollWheelReporting != true) return
        fire("Scroll") { it.reportScrollWheel(id, up, lines) }
    }

    // endregion

    // region Mac alerts

    /**
     * Presses [buttonIndex] on the alert in front on the Mac. The Mac reports
     * success only by the alert going away, so the buttons come back if it
     * neither does that nor rejects the answer in time.
     */
    fun answerMacAlert(alertID: String, buttonIndex: Int, suppress: Boolean, entered: Map<String, String>) {
        val alert = macAlerts.topAlert?.takeIf { it.id == alertID } ?: return
        val c = client ?: return
        val answer = macAlerts.beginAnswer(alertID, buttonIndex) ?: return
        val inputs = MacAlertTracker.valuesToSend(alert, entered)
        val suppressEffective = suppress && alert.suppressionLabel != null && alert.buttons[buttonIndex].rememberable
        BuddyLog.log("Answering Mac alert $alertID: button $buttonIndex, ${inputs.size} input(s)")
        main.launch {
            try {
                c.answerModalAlert(alertID, buttonIndex, suppressEffective, inputs)
                delay(ALERT_ANSWER_TIMEOUT_MILLIS)
                BuddyLog.log("No word from the Mac about the answer to alert $alertID")
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                BuddyLog.log("Answer to alert $alertID failed: $e")
            }
            macAlerts.answerTimedOut(alertID, answer)
        }
    }

    // endregion

    // region Host events

    private fun handle(event: HostMessage) {
        when (event) {
            is HostMessage.Delivery -> {
                if (event.chatID == openChatID) messages = Transcript.apply(event.message, messages, event.chatID)
            }
            is HostMessage.TypingStatus -> if (event.participant == Participant.AGENT) {
                typingChats = if (event.isTyping) typingChats + event.chatID else typingChats - event.chatID
            }
            is HostMessage.MessagesRemoved -> if (event.chatID == openChatID) {
                val ids = event.messageIDs.toSet()
                messages = messages.filter { it.uniqueID !in ids }
            }
            is HostMessage.ChatListChanged -> chats = event.chats
            is HostMessage.Unpaired -> {
                BuddyLog.log("The Mac unpaired this phone")
                forgetPairing(deleteRoom = false)
            }
            is HostMessage.StreamConfig -> stream?.let {
                stream = it.receiving(event.config, earlyStreamConfigs)
                missingConfigKeyframes.frameDecoded()
            }
            is HostMessage.StreamEnded -> stream?.let {
                if (it.streamID == event.streamID) stream = it.copy(streamID = null, ended = event.reason)
            }
            is HostMessage.AiAvailabilityChanged -> {
                val wasAvailable = aiAvailable
                aiAvailable = event.available
                if (!event.available && tab == Tab.CHATS) tab = Tab.SESSIONS
                if (event.available && !wasAvailable) refreshHome()
            }
            is HostMessage.MacStatusChanged -> applyMacStatus(event.status)
            is HostMessage.ModalAlertAnswerRejected -> {
                BuddyLog.log("The Mac rejected the answer to alert ${event.alertID}")
                macAlerts.macRejected(event.alertID)
            }
            is HostMessage.SessionTree -> sessions = flatten(event.tree)
            is HostMessage.StreamStarted -> {
                // A start whose request timed out here: nobody will show it, so don't let the Mac keep encoding it.
                val id = event.started.streamID
                if (stream?.streamID != id) {
                    BuddyLog.log("Stopping stream $id, which started after its request was abandoned")
                    fire("Stop stray stream") { it.stopSessionStream(id) }
                }
            }
            else -> Unit
        }
    }

    /** The flat list the Sessions tab shows, from a pushed window > tab > pane tree. */
    private fun flatten(tree: CompanionSessionTree): List<CompanionSessionSummary> =
        tree.windows.asSequence()
            .flatMap { it.tabs }
            .flatMap { it.panes }
            .flatMap { pane -> sequenceOf(pane.session) + pane.peers.map { it.session } }
            .distinctBy { it.guid }
            .toList()

    // endregion

    // region Reconnect

    /** The current client's connection failed. Callers check the failure is the current client's. */
    private fun connectionLost(error: Throwable) {
        // A failure in the Noise layer leaves the socket itself open; close it rather than wait for the relay to
        // displace it. Even mid-reconnect: closing fails the attempt's waiting requests, so the attempt retries.
        client?.let { dead -> io.launch { dead.close() } }
        if (isReconnecting) return
        BuddyLog.log("Connection lost: $error")
        client = null
        applyMacStatus(CompanionMacStatus(), fromMac = false)
        typingChats = emptySet()
        stream = stream?.copy(streamID = null, config = null)
        if (phase != Phase.Home) return
        val code = identity.pairingCode() ?: run {
            phase = Phase.Launch
            return
        }
        isReconnecting = true
        reconnectStatus = app.getString(R.string.status_reconnecting)
        reconnectJob?.cancel()
        reconnectJob = main.launch {
            connectWithRetries(
                code,
                retry = true,
                initialError = error as? Exception,
                onFailure = { attempt, e, willRetry ->
                    if (willRetry) {
                        reconnectStatus = app.getString(R.string.status_retrying, attempt + 1)
                    } else {
                        // Retrying can't fix this: say why instead of spinning in the banner forever.
                        pairing = PairingUiState(isReconnect = true, error = userMessage(e), errorDetails = e.toString())
                        activeCode = code
                        activeIsReconnect = true
                        phase = Phase.Pairing
                    }
                },
            ) {
                establish(code, isReconnect = true)
                if (negotiate()) {
                    refreshLists()
                    ensureStillConnected()
                    resumeAfterReconnect()
                    BuddyLog.log("Reconnected")
                }
            }
            isReconnecting = false
            reconnectStatus = null
            reconnectJob = null
        }
    }

    private fun stopReconnecting() {
        reconnectJob?.cancel()
        reconnectJob = null
        isReconnecting = false
        reconnectStatus = null
    }

    /** Restores the open conversation's subscription and the live stream. */
    private fun resumeAfterReconnect() {
        openChatID?.let { chatID ->
            isLoadingConversation = true
            main.launch { loadConversation(chatID) }
        }
        stream?.takeIf { !it.paused && it.ended == null }?.let { startStream(it.guid) }
    }

    /** The app returned to the foreground: reconnect, or notice a dead connection now. */
    fun enterForeground() {
        backgroundDisconnect?.cancel()
        backgroundDisconnect = null
        val away = backgroundedAt?.let { SystemClock.elapsedRealtime() - it } ?: 0
        backgroundedAt = null
        // Android freezes a backgrounded app's process after about ten seconds, so the timer may
        // never have run: whatever connection or attempt there was is stale. Drop it now and
        // start fresh rather than ping a dead socket or wait out a frozen attempt's deadline.
        if (away >= BACKGROUND_GRACE_MILLIS) disconnectInBackground()
        backgroundGraceExpired = false
        if (reconnectOnForeground) {
            reconnectOnForeground = false
            if (phase == Phase.Pairing) retryPairing()
            return
        }
        if (phase != Phase.Home) return
        val c = client
        if (c == null || isReconnecting) {
            // No connection to restart the stream on: unpause it, and the reconnect restarts it when it finishes.
            stream?.takeIf { it.paused }?.let { stream = it.copy(paused = false) }
            if (!isReconnecting) connectionLost(TransportException.Closed())
            return
        }
        resumePausedStream()
        main.launch {
            try {
                withDeadline(PING_TIMEOUT_MILLIS, "Foreground liveness check") { c.ping() }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (client === c) connectionLost(e)
            }
        }
    }

    // endregion

    // region Unpair

    /** Tells the Mac this phone is leaving, then forgets the pairing. */
    fun unpair() {
        main.launch {
            client?.let { c ->
                try {
                    withDeadline(PING_TIMEOUT_MILLIS, "Unpair notice") { c.sendUnpairing() }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    BuddyLog.log("Unpair notice failed: $e")
                }
            }
            forgetPairing(deleteRoom = true)
        }
    }

    private fun forgetPairing(deleteRoom: Boolean) {
        val code = identity.pairingCode()
        // Unreadable keys are the usual reason to forget a pairing; the room is then left to the relay's idle TTL.
        val secret = try {
            identity.existingRoomSecret()
        } catch (e: UnreadableSecretException) {
            null
        }
        pairingJob?.cancel()
        pairingJob = null
        stopReconnecting()
        main.launch { dropClient() }
        if (deleteRoom && code != null && secret != null) {
            val roomName = establisher.roomName(code)
            io.launch {
                try {
                    val origin = ShardHostResolver.resolveDeleteOrigin(code) ?: return@launch
                    RelayRoomDeleter(origin).deleteRoom(roomName, secret)
                    BuddyLog.log("Relay room deleted")
                } catch (e: Exception) {
                    BuddyLog.log("Relay room delete failed (the relay’s idle TTL reclaims it): $e")
                }
            }
        }
        wipeAllKeyMaterial()
        clearPairedData()
        showSettings = false
        phase = Phase.Launch
    }

    private fun clearPairedData() {
        chats = emptyList()
        sessions = emptyList()
        path = emptyList()
        openChatID = null
        messages = emptyList()
        typingChats = emptySet()
        failedMessageIDs = emptySet()
        stream = null
        macRevision = 0
    }

    // endregion

    /** Sends something that needs no reply, logging (not surfacing) a failure. */
    private fun fire(label: String, scope: CoroutineScope = main, block: suspend (CompanionClient) -> Unit) {
        val c = client ?: return
        scope.launch {
            try {
                block(c)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                BuddyLog.log("$label failed: $e")
            }
        }
    }

    /** A request the Mac answers on its main thread: its timeout waits while that thread is blocked. */
    private suspend fun <T> macRequest(label: String, body: suspend () -> T): T =
        withMacDeadline(MAC_REQUEST_TIMEOUT_MILLIS, label, isMacBlocked = { macAlerts.status.mainBlocked }, body = body)

    private fun applyMacStatus(status: CompanionMacStatus, fromMac: Boolean = true) {
        macAlerts.apply(status, fromMac)
        updateLivenessProbe()
    }

    /**
     * While the Mac's main thread is blocked, requests wait without a deadline,
     * so ping now and then to notice a Mac that died meanwhile (iOS's MacLivenessProbe).
     */
    private fun updateLivenessProbe() {
        val c = client
        if (!macAlerts.status.mainBlocked || c == null) {
            livenessProbe?.cancel()
            livenessProbe = null
            return
        }
        if (livenessProbe != null) return
        livenessProbe = main.launch {
            try {
                while (true) {
                    delay(LIVENESS_PROBE_INTERVAL_MILLIS)
                    withDeadline(PING_TIMEOUT_MILLIS, "Liveness check while the Mac is blocked") { c.ping() }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                BuddyLog.log("The blocked Mac stopped answering pings: $e")
                livenessProbe = null
                if (client === c) connectionLost(e)
            }
        }
    }

    private fun requireClient(): CompanionClient = client ?: throw TransportException.Closed()

    companion object {
        private const val HELLO_TIMEOUT_MILLIS = 15_000L
        private const val PING_TIMEOUT_MILLIS = 5_000L

        /**
         * How long the connection outlives the app going to the background, for a quick switch away
         * and back. Shorter than the cached-app freezer's 10 s debounce, so the timer runs before
         * the process is frozen with its socket open.
         */
        private const val BACKGROUND_GRACE_MILLIS = 5_000L
        private const val MAC_REQUEST_TIMEOUT_MILLIS = 15_000L
        private const val DISPLACED_BACKOFF_MILLIS = 60_000L
        private const val QUOTA_BACKOFF_MILLIS = 30 * 60_000L
        private const val ALERT_ANSWER_TIMEOUT_MILLIS = 10_000L
        private const val LIVENESS_PROBE_INTERVAL_MILLIS = 10_000L

        /** The Mac encodes HEVC only; every Android 10+ device decodes it. */
        val STREAM_PARAMS = CompanionStreamParams(
            supportedCodecs = listOf(CompanionStreamCodec.HEVC),
            maxFrameRate = 30.0,
            maxMediaFrameVersion = 2,
        )
    }
}
