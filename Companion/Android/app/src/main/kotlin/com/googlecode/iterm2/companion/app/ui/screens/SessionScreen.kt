package com.googlecode.iterm2.companion.app.ui.screens

import android.graphics.Bitmap
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Keyboard
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.app.model.AppModel
import com.googlecode.iterm2.companion.app.model.HistoryTileStore
import com.googlecode.iterm2.companion.app.session.LiveCanvasHost
import com.googlecode.iterm2.companion.app.session.LiveCanvasLayout
import com.googlecode.iterm2.companion.app.session.LiveCanvasView
import com.googlecode.iterm2.companion.app.session.SessionKeyboardController
import com.googlecode.iterm2.companion.app.session.StreamDecoder
import com.googlecode.iterm2.companion.app.session.TerminalInputView
import com.googlecode.iterm2.companion.media.DecoderInput
import com.googlecode.iterm2.companion.media.VideoCodec
import com.googlecode.iterm2.companion.media.VideoDecoderConfig
import com.googlecode.iterm2.companion.wire.CompanionSelectionPhase
import com.googlecode.iterm2.companion.wire.CompanionSelectionPoint
import com.googlecode.iterm2.companion.wire.CompanionSelectionRange
import com.googlecode.iterm2.companion.wire.CompanionStreamEndReason

/**
 * A live session, port of SessionView.swift's live path: the video under its scrollback,
 * with selection, the keyboard and its accessory bar, a composer, browser controls for a
 * web page, and the card for a session waiting to start.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SessionScreen(model: AppModel, title: String, onBack: () -> Unit) {
    val stream = model.stream
    val context = LocalContext.current
    val keys = remember { SessionKeyboardController { model.sendKey(it) } }
    var terminalFocused by remember { mutableStateOf(false) }
    val inputView = remember { TerminalInputView(context, keys).apply { onFocusChange = { terminalFocused = it } } }
    var composerOpen by remember { mutableStateOf(false) }
    var draft by rememberSaveable { mutableStateOf("") }
    var canvasSize by remember { mutableStateOf(IntSize.Zero) }
    val isLive = stream?.isLive == true
    val failedTileText = stringResource(R.string.session_tile_failed)

    val decoder = remember {
        StreamDecoder(
            onNeedsKeyframe = { model.requestKeyframe() },
            onUnusable = { model.stream?.streamID?.let(model::streamUnusable) },
        )
    }

    fun showKeyboard() {
        if (model.stream?.isLive != true || !model.keyInputSupported) return
        inputView.showKeyboard()
        model.markSessionKeyboardRevealed()
    }

    val canvas = remember {
        LiveCanvasView(context, ModelCanvasHost(model) { showKeyboard() }).apply {
            onSurface = { surface -> if (surface != null) decoder.setSurface(surface) else decoder.detachSurfaceAndWait() }
        }
    }
    canvas.failedTileText = failedTileText

    DisposableEffect(Unit) {
        val streamID = { model.stream?.streamID }
        model.mediaSink = sink@{ frame ->
            val id = streamID() ?: return@sink
            if (frame.streamId != id.toLong()) return@sink
            model.liveTop = frame.liveTop
            if (model.stream?.config == null) {
                model.frameWithoutConfig(id)
                return@sink
            }
            val input = try {
                DecoderInput.fromMediaFrame(frame)
            } catch (e: Exception) {
                BuddyLog.log("Dropping malformed media frame: $e")
                null
            } ?: return@sink
            decoder.enqueue(input)
            model.ackStream(id, frame.ptsMilliseconds.toULong(), 0)
        }
        model.historyTiles.onSlotAvailable = { canvas.scheduleTileRefresh() }
        // The handles sit on column edges, which a row's layout can move.
        model.historyTiles.onRowLayoutsChanged = { canvas.invalidate() }
        onDispose {
            model.mediaSink = null
            model.historyTiles.onSlotAvailable = null
            model.historyTiles.onRowLayoutsChanged = null
            inputView.hideKeyboard()
            decoder.release()
        }
    }

    val config = stream?.config
    // Keyed on the parameter sets too: a fresh encoder at the same size sends new ones under the same generation.
    LaunchedEffect(config?.streamID, config?.generationId, config?.codecExtradata?.contentHashCode()) {
        val c = config ?: return@LaunchedEffect
        try {
            decoder.configure(VideoDecoderConfig.fromExtradata(VideoCodec.HEVC, c.codecExtradata, c.pixelWidth, c.pixelHeight))
        } catch (e: Exception) {
            BuddyLog.log("Stream config ${c.pixelWidth}x${c.pixelHeight} has unusable extradata: $e")
            model.streamUnusable(c.streamID)
        }
    }
    val layout = model.canvasLayout
    val browser = model.browserInputActive
    LaunchedEffect(layout, browser) { canvas.applyLayout() }
    LaunchedEffect(stream?.selection) { canvas.selectionChanged() }
    // An ended session drops every key, so the keyboard goes away with it.
    LaunchedEffect(isLive) {
        if (!isLive) {
            composerOpen = false
            inputView.hideKeyboard()
        }
    }
    // A web page raises the keyboard when one of its text fields gets focus, and lowers it after.
    LaunchedEffect(stream?.browserEditing, browser) {
        if (!browser) return@LaunchedEffect
        if (stream?.browserEditing == true) showKeyboard() else if (!composerOpen) inputView.hideKeyboard()
    }

    val imeVisible = WindowInsets.isImeVisible
    val launchPrompt = stream?.launchPrompt?.takeIf { isLive }
    val showTip = model.keyInputSupported && !model.didRevealSessionKeyboard && isLive && !browser && launchPrompt == null

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(title, maxLines = 1) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    // A page's editors aren't always detectable, so a web page offers the keyboard on demand.
                    if (browser && model.keyInputSupported) {
                        IconButton(onClick = { if (imeVisible && terminalFocused) inputView.hideKeyboard() else showKeyboard() }, enabled = isLive) {
                            Icon(Icons.Filled.Keyboard, contentDescription = stringResource(R.string.session_toggle_keyboard))
                        }
                    }
                    if (model.sessionResizeSupported && config?.isBrowser != true) {
                        val density = LocalDensity.current
                        IconButton(
                            onClick = {
                                with(density) { model.resizeForLegibility(canvasSize.width.toDp().value, canvasSize.height.toDp().value) }
                            },
                            enabled = isLive && canvasSize != IntSize.Zero && config?.canResize != false,
                        ) {
                            Icon(Icons.Filled.OpenInFull, contentDescription = stringResource(R.string.session_resize))
                        }
                    }
                },
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).imePadding().background(Color.Black)) {
            if (browser) {
                BrowserControlsBar(
                    navigation = stream?.browserNavigation,
                    isLive = isLive,
                    onBack = model::browserGoBack,
                    onForward = model::browserGoForward,
                    onReload = model::browserReload,
                    onStop = model::browserStopLoading,
                    onLoad = model::browserLoad,
                )
            }
            Box(Modifier.weight(1f).fillMaxWidth().onSizeChanged { canvasSize = it }, contentAlignment = Alignment.Center) {
                AndroidView(factory = { inputView }, modifier = Modifier.size(1.dp))
                AndroidView(factory = { canvas }, modifier = Modifier.fillMaxSize())
                StreamOverlay(stream)
                launchPrompt?.let { prompt ->
                    // The backdrop takes every touch, so none reaches the session behind the card.
                    Box(
                        Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.4f)).pointerInput(Unit) {
                            awaitPointerEventScope {
                                while (true) awaitPointerEvent().changes.forEach { it.consume() }
                            }
                        },
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(Modifier.verticalScroll(rememberScrollState())) {
                            LaunchPromptCard(
                                prompt = prompt,
                                isSending = stream.answeringPromptID == prompt.id,
                                onAnswer = { buttonID, text -> model.answerLaunchPrompt(prompt.id, buttonID, text) },
                            )
                        }
                    }
                }
                if (showTip) {
                    Surface(shape = CircleShape, color = MaterialTheme.colorScheme.inverseSurface, modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 28.dp, start = 24.dp, end = 24.dp)) {
                        Row(Modifier.padding(horizontal = 14.dp, vertical = 9.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Filled.Keyboard, contentDescription = null, modifier = Modifier.size(16.dp))
                            Text(stringResource(R.string.session_keyboard_tip), style = MaterialTheme.typography.labelLarge)
                        }
                    }
                }
            }
            if (model.keyInputSupported && isLive) {
                when {
                    composerOpen -> SessionComposer(
                        draft = draft,
                        onDraftChange = { draft = it },
                        onSend = {
                            keys.sendLiteral(draft)
                            draft = ""
                            composerOpen = false
                            showKeyboard()
                        },
                        onClose = {
                            composerOpen = false
                            showKeyboard()
                        },
                    )
                    // Only for the terminal's keyboard: arrows meant for the address field or a
                    // launch prompt's text must not go to the session.
                    imeVisible && terminalFocused -> SessionKeyboardAccessory(
                        keys = keys,
                        onCompose = { composerOpen = true },
                        onHideKeyboard = { inputView.hideKeyboard() },
                    )
                }
            }
        }
    }
}

/** The canvas's view of the model. */
private class ModelCanvasHost(private val model: AppModel, private val onTapToType: () -> Unit) : LiveCanvasHost {
    override val layout: LiveCanvasLayout? get() = model.canvasLayout
    override val liveTop: Long get() = model.liveTop
    override val isBrowser: Boolean get() = model.browserInputActive
    override val browserEditing: Boolean get() = model.stream?.browserEditing == true
    override val selection: CompanionSelectionRange? get() = model.stream?.selection
    override val selectionSupported: Boolean get() = model.selectionSupported
    override val wheelMode: Boolean get() = model.stream?.config?.let { it.altScreen && it.scrollWheelReporting } == true
    override val clipboardHasText: Boolean get() = model.clipboardHasText

    override fun rowEdges(absLine: Long): List<Double>? = model.historyTiles.rowLayoutEdges(absLine, model.liveTop)
    override fun cachedTile(firstAbsLine: Long): HistoryTileStore.Tile<Bitmap>? = model.historyTiles.cachedTile(firstAbsLine)
    override fun invalidateTile(firstAbsLine: Long) = model.historyTiles.invalidate(firstAbsLine)
    override fun requestTile(firstAbsLine: Long, lineCount: Int, completion: (HistoryTileStore.Outcome<Bitmap>) -> Unit) =
        model.historyTiles.request(firstAbsLine, lineCount, completion)
    override fun cancelPendingTiles(firstAbsLines: Set<Long>) = model.historyTiles.cancelPending(firstAbsLines)
    override fun sendSelection(phase: CompanionSelectionPhase, point: CompanionSelectionPoint) = model.sendSelection(phase, point)
    override fun clearSelection() = model.clearSelection()
    override fun copySelection() = model.copySelection()
    override fun selectAll() = model.selectAll()
    override fun paste() = model.paste()
    override fun wheel(up: Boolean, lines: Int) = model.scroll(up, lines)
    override fun browserTap(x: Double, y: Double) = model.browserTap(x, y)
    override fun browserScroll(x: Double, y: Double, deltaX: Double, deltaY: Double) = model.browserScroll(x, y, deltaX, deltaY)
    override fun tapToType() = onTapToType()
}

@Composable
private fun StreamOverlay(stream: AppModel.StreamState?) {
    val message = when {
        stream == null -> null
        stream.error != null -> stream.error
        stream.ended == CompanionStreamEndReason.SESSION_CLOSED -> stringResource(R.string.session_ended_closed)
        stream.ended == CompanionStreamEndReason.ERROR -> stringResource(R.string.session_ended_error)
        stream.ended == CompanionStreamEndReason.DATA_LIMIT_REACHED -> stringResource(R.string.session_ended_data_limit)
        else -> null
    }
    when {
        message != null -> Text(
            message,
            color = Color.White,
            textAlign = TextAlign.Center,
            style = MaterialTheme.typography.bodyLarge,
            modifier = Modifier.background(Color.Black.copy(alpha = 0.6f)).padding(32.dp),
        )
        stream?.config == null -> CircularProgressIndicator(color = Color.White)
    }
}
