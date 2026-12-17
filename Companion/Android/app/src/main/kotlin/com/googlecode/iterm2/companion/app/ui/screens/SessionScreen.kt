package com.googlecode.iterm2.companion.app.ui.screens

import android.view.SurfaceHolder
import android.view.SurfaceView
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Keyboard
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.app.model.AppModel
import com.googlecode.iterm2.companion.app.session.StreamDecoder
import com.googlecode.iterm2.companion.app.session.TerminalInputView
import com.googlecode.iterm2.companion.media.DecoderInput
import com.googlecode.iterm2.companion.media.VideoCodec
import com.googlecode.iterm2.companion.media.VideoDecoderConfig
import com.googlecode.iterm2.companion.wire.CompanionKeyEvent
import com.googlecode.iterm2.companion.wire.CompanionKeyModifiers
import com.googlecode.iterm2.companion.wire.CompanionSpecialKey
import com.googlecode.iterm2.companion.wire.CompanionStreamEndReason

/** A live view of one terminal session, with keyboard input. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SessionScreen(model: AppModel, title: String, onBack: () -> Unit) {
    val stream = model.stream
    var control by remember { mutableStateOf(false) }
    var option by remember { mutableStateOf(false) }
    val decoder = remember {
        StreamDecoder(
            onNeedsKeyframe = { model.requestKeyframe() },
            onUnusable = { model.stream?.streamID?.let(model::streamUnusable) },
        )
    }
    val context = LocalContext.current
    val inputView = remember {
        TerminalInputView(
            context,
            onKey = { model.sendKey(it) },
            modifiers = {
                CompanionKeyModifiers(control = control, shift = false, leftOption = option, rightOption = false).also {
                    control = false
                    option = false
                }
            },
        )
    }

    DisposableEffect(Unit) {
        val streamID = { model.stream?.streamID }
        model.mediaSink = sink@{ frame ->
            val id = streamID() ?: return@sink
            if (frame.streamId != id.toLong()) return@sink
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
        onDispose {
            model.mediaSink = null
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
                    if (model.keyInputSupported) {
                        IconButton(onClick = { inputView.showKeyboard() }) {
                            Icon(Icons.Filled.Keyboard, contentDescription = stringResource(R.string.session_show_keyboard))
                        }
                    }
                },
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).imePadding().background(Color.Black)) {
            Box(
                Modifier.weight(1f).fillMaxWidth()
                    .pointerInput(Unit) { detectTapGestures(onTap = { if (model.keyInputSupported) inputView.showKeyboard() }) }
                    .pointerInput(Unit) {
                        var accumulated = 0f
                        detectVerticalDragGestures(onDragEnd = { accumulated = 0f }) { _, dy ->
                            accumulated += dy
                            val lineHeight = 24.dp.toPx()
                            val lines = (accumulated / lineHeight).toInt()
                            if (lines != 0) {
                                model.scroll(up = lines > 0, lines = kotlin.math.abs(lines))
                                accumulated -= lines * lineHeight
                            }
                        }
                    },
                contentAlignment = Alignment.Center,
            ) {
                AndroidView(factory = { inputView }, modifier = Modifier.size(1.dp))
                if (config != null) {
                    AndroidView(
                        factory = { ctx ->
                            SurfaceView(ctx).apply {
                                holder.addCallback(object : SurfaceHolder.Callback {
                                    override fun surfaceCreated(holder: SurfaceHolder) = decoder.setSurface(holder.surface)
                                    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
                                    override fun surfaceDestroyed(holder: SurfaceHolder) = decoder.detachSurfaceAndWait()
                                })
                            }
                        },
                        modifier = Modifier.aspectRatio(config.pixelWidth.toFloat() / config.pixelHeight.coerceAtLeast(1)),
                    )
                }
                StreamOverlay(stream)
            }
            if (model.keyInputSupported) {
                KeyBar(
                    control = control,
                    option = option,
                    onToggleControl = { control = !control },
                    onToggleOption = { option = !option },
                    onSpecial = { key ->
                        model.sendKey(
                            CompanionKeyEvent(
                                CompanionKeyEvent.Key.Special(key),
                                CompanionKeyModifiers(control = control, shift = false, leftOption = option, rightOption = false),
                            ),
                        )
                        control = false
                        option = false
                    },
                    onControlC = {
                        model.sendKey(
                            CompanionKeyEvent(
                                CompanionKeyEvent.Key.Text("c"),
                                CompanionKeyModifiers(control = true, shift = false, leftOption = false, rightOption = false),
                            ),
                        )
                        control = false
                        option = false
                    },
                )
            }
        }
    }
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
            modifier = Modifier.padding(32.dp),
        )
        stream?.config == null -> CircularProgressIndicator(color = Color.White)
    }
}

@Composable
private fun KeyBar(
    control: Boolean,
    option: Boolean,
    onToggleControl: () -> Unit,
    onToggleOption: () -> Unit,
    onSpecial: (CompanionSpecialKey) -> Unit,
    onControlC: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).horizontalScroll(rememberScrollState())
            .padding(horizontal = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TextButton(onClick = { onSpecial(CompanionSpecialKey.ESCAPE) }) { Text(stringResource(R.string.key_esc)) }
        TextButton(onClick = { onSpecial(CompanionSpecialKey.TAB) }) { Text(stringResource(R.string.key_tab)) }
        FilterChip(selected = control, onClick = onToggleControl, label = { Text(stringResource(R.string.key_ctrl)) })
        FilterChip(selected = option, onClick = onToggleOption, label = { Text(stringResource(R.string.key_opt)) })
        TextButton(onClick = onControlC) { Text(stringResource(R.string.key_control_c)) }
        TextButton(onClick = { onSpecial(CompanionSpecialKey.UP) }) { Text("↑") }
        TextButton(onClick = { onSpecial(CompanionSpecialKey.DOWN) }) { Text("↓") }
        TextButton(onClick = { onSpecial(CompanionSpecialKey.LEFT) }) { Text("←") }
        TextButton(onClick = { onSpecial(CompanionSpecialKey.RIGHT) }) { Text("→") }
    }
}
