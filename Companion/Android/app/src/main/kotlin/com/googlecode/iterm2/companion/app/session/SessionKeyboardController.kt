package com.googlecode.iterm2.companion.app.session

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.googlecode.iterm2.companion.wire.CompanionKeyEvent
import com.googlecode.iterm2.companion.wire.CompanionKeyModifiers
import com.googlecode.iterm2.companion.wire.CompanionSpecialKey

/**
 * The state of a sticky modifier key. [ARMED] applies to exactly the next key and then
 * releases; [LOCKED] stays until tapped off.
 */
enum class ModifierState {
    OFF,
    ARMED,
    LOCKED,
    ;

    val isActive: Boolean get() = this != OFF
}

/**
 * Turns every key the session gets, from the accessory bar or the keyboard, into key
 * events, so an armed modifier applies to whatever key comes next wherever it comes from.
 * Port of SessionKeyboardController.swift. Main thread only.
 */
class SessionKeyboardController(private val send: (CompanionKeyEvent) -> Unit) {
    enum class Modifier { CONTROL, LEFT_OPTION, RIGHT_OPTION }

    var control by mutableStateOf(ModifierState.OFF)
        private set
    var leftOption by mutableStateOf(ModifierState.OFF)
        private set
    var rightOption by mutableStateOf(ModifierState.OFF)
        private set

    /** Whether the tray of modifiers, function keys and navigation keys is showing. */
    var expanded by mutableStateOf(false)
        private set

    private val anyArmed: Boolean
        get() = control == ModifierState.ARMED || leftOption == ModifierState.ARMED || rightOption == ModifierState.ARMED

    /**
     * The modifiers in effect. Shift is left out: the keyboard already delivers shifted
     * characters, and no accessory key needs it.
     */
    private fun currentModifiers() = CompanionKeyModifiers(
        control = control.isActive,
        shift = false,
        leftOption = leftOption.isActive,
        rightOption = rightOption.isActive,
    )

    /** Releases armed modifiers after a key; locked ones stay. */
    private fun consumeArmed() {
        if (control == ModifierState.ARMED) control = ModifierState.OFF
        if (leftOption == ModifierState.ARMED) leftOption = ModifierState.OFF
        if (rightOption == ModifierState.ARMED) rightOption = ModifierState.OFF
    }

    /**
     * Typed text, usually one character but sometimes several at once (a paste or a
     * composed string). An armed modifier applies only to the first character, so armed
     * Ctrl with "the" sends ^T and then "he".
     */
    fun sendText(text: String) {
        if (text.isEmpty()) return
        if (anyArmed && text.codePointCount(0, text.length) > 1) {
            val first = text.substring(0, text.offsetByCodePoints(0, 1))
            send(CompanionKeyEvent(CompanionKeyEvent.Key.Text(first), currentModifiers()))
            consumeArmed()
            send(CompanionKeyEvent(CompanionKeyEvent.Key.Text(text.substring(first.length)), currentModifiers()))
            return
        }
        send(CompanionKeyEvent(CompanionKeyEvent.Key.Text(text), currentModifiers()))
        consumeArmed()
    }

    /** A named key, with any armed or locked modifier (Ctrl+arrow, say). */
    fun sendSpecial(key: CompanionSpecialKey) {
        send(CompanionKeyEvent(CompanionKeyEvent.Key.Special(key), currentModifiers()))
        consumeArmed()
    }

    /**
     * A hardware key with modifiers of its own, which add to the sticky ones. The sticky
     * modifiers are spent as for any other key.
     */
    fun sendHardware(key: CompanionKeyEvent.Key, held: CompanionKeyModifiers) {
        val sticky = currentModifiers()
        send(
            CompanionKeyEvent(
                key,
                CompanionKeyModifiers(
                    control = sticky.control || held.control,
                    shift = held.shift,
                    leftOption = sticky.leftOption || held.leftOption,
                    rightOption = sticky.rightOption || held.rightOption,
                ),
            ),
        )
        consumeArmed()
    }

    /**
     * The interrupt key: always Control+C, whatever is armed. It counts as the next key, so
     * it spends an armed modifier rather than leave it for the key after.
     */
    fun sendControlC() {
        send(CompanionKeyEvent(CompanionKeyEvent.Key.Text("c"), CompanionKeyModifiers(control = true, shift = false, leftOption = false, rightOption = false)))
        consumeArmed()
    }

    /** A whole string at once with no modifiers, as the composer's Send types it. */
    fun sendLiteral(text: String) {
        if (text.isEmpty()) return
        send(CompanionKeyEvent(CompanionKeyEvent.Key.Text(text), CompanionKeyModifiers.NONE))
    }

    fun state(modifier: Modifier): ModifierState = when (modifier) {
        Modifier.CONTROL -> control
        Modifier.LEFT_OPTION -> leftOption
        Modifier.RIGHT_OPTION -> rightOption
    }

    private fun setState(modifier: Modifier, value: ModifierState) {
        when (modifier) {
            Modifier.CONTROL -> control = value
            Modifier.LEFT_OPTION -> leftOption = value
            Modifier.RIGHT_OPTION -> rightOption = value
        }
    }

    /** A tap arms a modifier that is off and turns off one that is armed or locked. */
    fun tapModifier(modifier: Modifier) {
        val value = if (state(modifier) == ModifierState.OFF) ModifierState.ARMED else ModifierState.OFF
        setState(modifier, value)
        if (value != ModifierState.OFF) clearOppositeOption(modifier)
    }

    /** A double tap locks a modifier until it is tapped off. */
    fun lockModifier(modifier: Modifier) {
        setState(modifier, ModifierState.LOCKED)
        clearOppositeOption(modifier)
    }

    /**
     * The Mac's key mapper reads only one Option side, so arming both would quietly use
     * one side's behavior. Turning one side on turns the other off.
     */
    private fun clearOppositeOption(modifier: Modifier) {
        when (modifier) {
            Modifier.LEFT_OPTION -> rightOption = ModifierState.OFF
            Modifier.RIGHT_OPTION -> leftOption = ModifierState.OFF
            Modifier.CONTROL -> Unit
        }
    }

    fun toggleExpanded() {
        expanded = !expanded
    }

    /** Clears modifiers and the tray, so nothing armed for one session reaches another. */
    fun reset() {
        control = ModifierState.OFF
        leftOption = ModifierState.OFF
        rightOption = ModifierState.OFF
        expanded = false
    }
}
