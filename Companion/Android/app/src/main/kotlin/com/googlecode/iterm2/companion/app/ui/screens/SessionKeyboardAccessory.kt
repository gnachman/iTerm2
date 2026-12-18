package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.EditNote
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.KeyboardHide
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.session.ModifierState
import com.googlecode.iterm2.companion.app.session.SessionKeyboardController
import com.googlecode.iterm2.companion.wire.CompanionSpecialKey

private val KeyHeight = 38.dp
private val KeyShape = RoundedCornerShape(7.dp)

/**
 * The row of terminal keys over the keyboard, port of SessionKeyboardAccessory.swift: the
 * most used keys, and a tray of sticky modifiers, navigation keys and function keys. A tap
 * on a modifier arms it for the next key; a double tap locks it.
 */
@Composable
fun SessionKeyboardAccessory(
    keys: SessionKeyboardController,
    onCompose: () -> Unit,
    onHideKeyboard: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(tonalElevation = 3.dp, modifier = modifier.fillMaxWidth()) {
        Column(Modifier.padding(horizontal = 8.dp, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                TextKey(stringResource(R.string.key_esc)) { keys.sendSpecial(CompanionSpecialKey.ESCAPE) }
                TextKey(stringResource(R.string.key_control_c)) { keys.sendControlC() }
                TextKey(stringResource(R.string.key_tab)) { keys.sendSpecial(CompanionSpecialKey.TAB) }
                Spacer(Modifier.width(4.dp))
                IconKey(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.key_left)) { keys.sendSpecial(CompanionSpecialKey.LEFT) }
                IconKey(Icons.Filled.ArrowDownward, stringResource(R.string.key_down)) { keys.sendSpecial(CompanionSpecialKey.DOWN) }
                IconKey(Icons.Filled.ArrowUpward, stringResource(R.string.key_up)) { keys.sendSpecial(CompanionSpecialKey.UP) }
                IconKey(Icons.AutoMirrored.Filled.ArrowForward, stringResource(R.string.key_right)) { keys.sendSpecial(CompanionSpecialKey.RIGHT) }
                Spacer(Modifier.width(4.dp))
                IconKey(Icons.Filled.EditNote, stringResource(R.string.session_compose), onCompose)
                IconKey(
                    if (keys.expanded) Icons.Filled.ExpandMore else Icons.Filled.ExpandLess,
                    stringResource(if (keys.expanded) R.string.session_fewer_keys else R.string.session_more_keys),
                ) { keys.toggleExpanded() }
                IconKey(Icons.Filled.KeyboardHide, stringResource(R.string.session_hide_keyboard), onHideKeyboard)
            }
            if (keys.expanded) {
                HorizontalDivider()
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    ModifierKey("⌃", stringResource(R.string.key_ctrl), keys.control,
                        onTap = { keys.tapModifier(SessionKeyboardController.Modifier.CONTROL) },
                        onDoubleTap = { keys.lockModifier(SessionKeyboardController.Modifier.CONTROL) })
                    ModifierKey("⌥", stringResource(R.string.key_option_left), keys.leftOption,
                        onTap = { keys.tapModifier(SessionKeyboardController.Modifier.LEFT_OPTION) },
                        onDoubleTap = { keys.lockModifier(SessionKeyboardController.Modifier.LEFT_OPTION) })
                    ModifierKey("⌥", stringResource(R.string.key_option_right), keys.rightOption,
                        onTap = { keys.tapModifier(SessionKeyboardController.Modifier.RIGHT_OPTION) },
                        onDoubleTap = { keys.lockModifier(SessionKeyboardController.Modifier.RIGHT_OPTION) })
                    Spacer(Modifier.width(4.dp))
                    TextKey(stringResource(R.string.key_home)) { keys.sendSpecial(CompanionSpecialKey.HOME) }
                    TextKey(stringResource(R.string.key_end)) { keys.sendSpecial(CompanionSpecialKey.END) }
                    TextKey(stringResource(R.string.key_delete)) { keys.sendSpecial(CompanionSpecialKey.FORWARD_DELETE) }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    TextKey(stringResource(R.string.key_page_up)) { keys.sendSpecial(CompanionSpecialKey.PAGE_UP) }
                    TextKey(stringResource(R.string.key_page_down)) { keys.sendSpecial(CompanionSpecialKey.PAGE_DOWN) }
                    Spacer(Modifier.weight(2f))
                }
                FunctionKeyRow(keys, FIRST_FUNCTION_KEYS)
                FunctionKeyRow(keys, SECOND_FUNCTION_KEYS)
            }
        }
    }
}

private val FIRST_FUNCTION_KEYS = listOf(
    CompanionSpecialKey.F1, CompanionSpecialKey.F2, CompanionSpecialKey.F3,
    CompanionSpecialKey.F4, CompanionSpecialKey.F5, CompanionSpecialKey.F6,
)
private val SECOND_FUNCTION_KEYS = listOf(
    CompanionSpecialKey.F7, CompanionSpecialKey.F8, CompanionSpecialKey.F9,
    CompanionSpecialKey.F10, CompanionSpecialKey.F11, CompanionSpecialKey.F12,
)

@Composable
private fun FunctionKeyRow(keys: SessionKeyboardController, row: List<CompanionSpecialKey>) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        // The enum's names are the keys' labels, F1 through F12, the same in every language.
        for (key in row) TextKey(key.name) { keys.sendSpecial(key) }
    }
}

@Composable
private fun RowScope.KeyCap(
    active: Boolean = false,
    description: String? = null,
    onTap: () -> Unit,
    onDoubleTap: (() -> Unit)? = null,
    content: @Composable () -> Unit,
) {
    val haptics = LocalHapticFeedback.current
    val colors = MaterialTheme.colorScheme
    @OptIn(ExperimentalFoundationApi::class)
    Box(
        Modifier.weight(1f).height(KeyHeight)
            .background(if (active) colors.primary else colors.onSurface.copy(alpha = 0.1f), KeyShape)
            .border(0.5.dp, colors.onSurface.copy(alpha = 0.12f), KeyShape)
            .combinedClickable(
                role = Role.Button,
                onClickLabel = description,
                onClick = {
                    haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    onTap()
                },
                onDoubleClick = onDoubleTap?.let { action ->
                    {
                        haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        action()
                    }
                },
            ),
        contentAlignment = Alignment.Center,
    ) {
        content()
    }
}

@Composable
private fun RowScope.TextKey(title: String, onTap: () -> Unit) {
    KeyCap(onTap = onTap) {
        Text(title, fontSize = 15.sp, fontWeight = FontWeight.Medium, maxLines = 1)
    }
}

@Composable
private fun RowScope.IconKey(icon: ImageVector, description: String, onTap: () -> Unit) {
    KeyCap(description = description, onTap = onTap) {
        Icon(icon, contentDescription = description, modifier = Modifier.size(18.dp))
    }
}

/** A sticky modifier: a glyph over a caption, colored while armed or locked, with a lock when locked. */
@Composable
private fun RowScope.ModifierKey(glyph: String, caption: String, state: ModifierState, onTap: () -> Unit, onDoubleTap: () -> Unit) {
    val tint = if (state.isActive) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurface
    KeyCap(active = state.isActive, description = caption, onTap = onTap, onDoubleTap = onDoubleTap) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(glyph, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = tint)
            Text(caption, fontSize = 9.sp, color = tint)
        }
        if (state == ModifierState.LOCKED) {
            Box(Modifier.fillMaxWidth().padding(3.dp), contentAlignment = Alignment.TopEnd) {
                Icon(Icons.Filled.Lock, contentDescription = null, tint = tint, modifier = Modifier.size(9.dp))
            }
        }
    }
}

/**
 * A place to write a line before typing it into the session, port of the iOS composer:
 * Send types the draft all at once with no Return, and Close keeps it for next time.
 */
@Composable
fun SessionComposer(
    draft: String,
    onDraftChange: (String) -> Unit,
    onSend: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    Surface(tonalElevation = 3.dp, modifier = modifier.fillMaxWidth()) {
        Column(Modifier.padding(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            OutlinedTextField(
                value = draft,
                onValueChange = onDraftChange,
                placeholder = { Text(stringResource(R.string.composer_placeholder)) },
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false),
                modifier = Modifier.fillMaxWidth().heightIn(min = 72.dp, max = 160.dp).focusRequester(focus),
            )
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onClose) {
                    Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.close))
                }
                Spacer(Modifier.weight(1f))
                Button(onClick = onSend, enabled = draft.isNotEmpty()) { Text(stringResource(R.string.send)) }
            }
        }
    }
}
