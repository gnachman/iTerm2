package com.googlecode.iterm2.companion.app.session

import android.annotation.SuppressLint
import android.content.Context
import android.text.InputType
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import com.googlecode.iterm2.companion.wire.CompanionKeyEvent
import com.googlecode.iterm2.companion.wire.CompanionKeyModifiers
import com.googlecode.iterm2.companion.wire.CompanionSpecialKey

/**
 * An invisible view that takes the soft keyboard (and any hardware keyboard)
 * and turns what is typed into key events for the session, the counterpart of
 * CompanionKeyboardInputView's pass-through mode. It holds no text of its own:
 * the session owns the real buffer.
 */
@SuppressLint("ViewConstructor")
class TerminalInputView(
    context: Context,
    /** Receives each key; [modifiers] supplies (and consumes) one-shot modifiers from the accessory bar. */
    private val onKey: (CompanionKeyEvent) -> Unit,
    private val modifiers: () -> CompanionKeyModifiers,
) : View(context) {
    private val deadKeys = DeadKeys()

    /** Text an IME is composing; sent when it is committed or finished. */
    private var composing = ""

    init {
        isFocusable = true
        isFocusableInTouchMode = true
    }

    override fun onCheckIsTextEditor() = true

    fun showKeyboard() {
        requestFocus()
        context.getSystemService(InputMethodManager::class.java)?.showSoftInput(this, 0)
    }

    fun hideKeyboard() {
        context.getSystemService(InputMethodManager::class.java)?.hideSoftInputFromWindow(windowToken, 0)
    }

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection {
        // Visible-password keeps IMEs from composing, autocorrecting, or learning what is typed.
        outAttrs.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD or
            InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        outAttrs.imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_FLAG_NO_FULLSCREEN or
            EditorInfo.IME_ACTION_NONE
        return object : BaseInputConnection(this, false) {
            override fun commitText(text: CharSequence, newCursorPosition: Int): Boolean {
                // The committed text replaces whatever was being composed.
                composing = ""
                sendText(text.toString())
                return true
            }

            override fun setComposingText(text: CharSequence, newCursorPosition: Int): Boolean {
                // An IME that composes anyway: hold the text until it commits or finishes.
                composing = text.toString()
                return true
            }

            override fun finishComposingText(): Boolean {
                val text = composing
                composing = ""
                sendText(text)
                return true
            }

            override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
                repeat(beforeLength.coerceAtMost(MAX_REPEAT)) { sendSpecial(CompanionSpecialKey.BACKSPACE) }
                repeat(afterLength.coerceAtMost(MAX_REPEAT)) { sendSpecial(CompanionSpecialKey.FORWARD_DELETE) }
                return true
            }

            override fun sendKeyEvent(event: KeyEvent): Boolean {
                if (event.action == KeyEvent.ACTION_DOWN) handleKeyDown(event)
                return true
            }
        }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean =
        handleKeyDown(event) || super.onKeyDown(keyCode, event)

    private fun handleKeyDown(event: KeyEvent): Boolean {
        SPECIAL_KEYS[event.keyCode]?.let {
            send(CompanionKeyEvent.Key.Special(it), hardwareModifiers(event))
            return true
        }
        if (event.keyCode == KeyEvent.KEYCODE_ENTER || event.keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER) {
            sendText("\n")
            return true
        }
        // With Ctrl held, getUnicodeChar ignores it, giving the plain letter to send with the modifier.
        val unicode = event.getUnicodeChar(event.metaState and (KeyEvent.META_CTRL_MASK or KeyEvent.META_ALT_MASK).inv())
        if (unicode == 0) return false
        val text = deadKeys.text(unicode) ?: return true
        send(CompanionKeyEvent.Key.Text(text), hardwareModifiers(event))
        return true
    }

    private fun hardwareModifiers(event: KeyEvent): CompanionKeyModifiers {
        val armed = modifiers()
        return CompanionKeyModifiers(
            control = armed.control || event.isCtrlPressed,
            shift = event.isShiftPressed,
            leftOption = armed.leftOption || (event.metaState and KeyEvent.META_ALT_LEFT_ON != 0),
            rightOption = armed.rightOption || (event.metaState and KeyEvent.META_ALT_RIGHT_ON != 0),
        )
    }

    private fun sendText(text: String) {
        if (text.isEmpty()) return
        val mods = modifiers()
        if (mods != CompanionKeyModifiers.NONE && text.codePointCount(0, text.length) > 1) {
            // A modifier applies to the next key only.
            val first = text.substring(0, text.offsetByCodePoints(0, 1))
            onKey(CompanionKeyEvent(CompanionKeyEvent.Key.Text(first), mods))
            onKey(CompanionKeyEvent(CompanionKeyEvent.Key.Text(text.substring(first.length)), modifiers()))
        } else {
            onKey(CompanionKeyEvent(CompanionKeyEvent.Key.Text(text), mods))
        }
    }

    private fun sendSpecial(key: CompanionSpecialKey) = send(CompanionKeyEvent.Key.Special(key), modifiers())

    private fun send(key: CompanionKeyEvent.Key, mods: CompanionKeyModifiers) = onKey(CompanionKeyEvent(key, mods))

    private companion object {
        const val MAX_REPEAT = 64

        val SPECIAL_KEYS = mapOf(
            KeyEvent.KEYCODE_ESCAPE to CompanionSpecialKey.ESCAPE,
            KeyEvent.KEYCODE_TAB to CompanionSpecialKey.TAB,
            KeyEvent.KEYCODE_DEL to CompanionSpecialKey.BACKSPACE,
            KeyEvent.KEYCODE_FORWARD_DEL to CompanionSpecialKey.FORWARD_DELETE,
            KeyEvent.KEYCODE_DPAD_UP to CompanionSpecialKey.UP,
            KeyEvent.KEYCODE_DPAD_DOWN to CompanionSpecialKey.DOWN,
            KeyEvent.KEYCODE_DPAD_LEFT to CompanionSpecialKey.LEFT,
            KeyEvent.KEYCODE_DPAD_RIGHT to CompanionSpecialKey.RIGHT,
            KeyEvent.KEYCODE_MOVE_HOME to CompanionSpecialKey.HOME,
            KeyEvent.KEYCODE_MOVE_END to CompanionSpecialKey.END,
            KeyEvent.KEYCODE_PAGE_UP to CompanionSpecialKey.PAGE_UP,
            KeyEvent.KEYCODE_PAGE_DOWN to CompanionSpecialKey.PAGE_DOWN,
            KeyEvent.KEYCODE_INSERT to CompanionSpecialKey.INSERT,
            KeyEvent.KEYCODE_F1 to CompanionSpecialKey.F1,
            KeyEvent.KEYCODE_F2 to CompanionSpecialKey.F2,
            KeyEvent.KEYCODE_F3 to CompanionSpecialKey.F3,
            KeyEvent.KEYCODE_F4 to CompanionSpecialKey.F4,
            KeyEvent.KEYCODE_F5 to CompanionSpecialKey.F5,
            KeyEvent.KEYCODE_F6 to CompanionSpecialKey.F6,
            KeyEvent.KEYCODE_F7 to CompanionSpecialKey.F7,
            KeyEvent.KEYCODE_F8 to CompanionSpecialKey.F8,
            KeyEvent.KEYCODE_F9 to CompanionSpecialKey.F9,
            KeyEvent.KEYCODE_F10 to CompanionSpecialKey.F10,
            KeyEvent.KEYCODE_F11 to CompanionSpecialKey.F11,
            KeyEvent.KEYCODE_F12 to CompanionSpecialKey.F12,
        )
    }
}
