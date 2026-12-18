package com.googlecode.iterm2.companion.app.session

import com.googlecode.iterm2.companion.wire.CompanionKeyEvent
import com.googlecode.iterm2.companion.wire.CompanionKeyModifiers
import com.googlecode.iterm2.companion.wire.CompanionSpecialKey
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class SessionKeyboardControllerTest {
    private val sent = mutableListOf<CompanionKeyEvent>()
    private val controller = SessionKeyboardController { sent += it }

    private fun mods(control: Boolean = false, shift: Boolean = false, left: Boolean = false, right: Boolean = false) =
        CompanionKeyModifiers(control = control, shift = shift, leftOption = left, rightOption = right)

    private fun text(s: String, m: CompanionKeyModifiers = CompanionKeyModifiers.NONE) =
        CompanionKeyEvent(CompanionKeyEvent.Key.Text(s), m)

    @Test
    fun anArmedModifierAppliesToTheNextKeyOnly() {
        controller.tapModifier(SessionKeyboardController.Modifier.CONTROL)
        controller.sendText("a")
        controller.sendText("b")
        assertEquals(listOf(text("a", mods(control = true)), text("b")), sent)
        assertEquals(ModifierState.OFF, controller.control)
    }

    @Test
    fun anArmedModifierAppliesToTheFirstCharacterOfARun() {
        controller.tapModifier(SessionKeyboardController.Modifier.CONTROL)
        controller.sendText("the")
        assertEquals(listOf(text("t", mods(control = true)), text("he")), sent)
    }

    @Test
    fun aRunStartingWithAnAstralCharacterSplitsOnCodePoints() {
        controller.tapModifier(SessionKeyboardController.Modifier.LEFT_OPTION)
        controller.sendText("😀x")
        assertEquals(listOf(text("😀", mods(left = true)), text("x")), sent)
    }

    @Test
    fun aLockedModifierStaysOnForARun() {
        controller.lockModifier(SessionKeyboardController.Modifier.CONTROL)
        controller.sendText("ab")
        controller.sendSpecial(CompanionSpecialKey.UP)
        assertEquals(
            listOf(
                text("ab", mods(control = true)),
                CompanionKeyEvent(CompanionKeyEvent.Key.Special(CompanionSpecialKey.UP), mods(control = true)),
            ),
            sent,
        )
        assertEquals(ModifierState.LOCKED, controller.control)
        controller.tapModifier(SessionKeyboardController.Modifier.CONTROL)
        assertEquals(ModifierState.OFF, controller.control)
    }

    @Test
    fun theTwoOptionSidesExcludeEachOther() {
        controller.lockModifier(SessionKeyboardController.Modifier.LEFT_OPTION)
        controller.tapModifier(SessionKeyboardController.Modifier.RIGHT_OPTION)
        assertEquals(ModifierState.OFF, controller.leftOption)
        assertEquals(ModifierState.ARMED, controller.rightOption)
        controller.tapModifier(SessionKeyboardController.Modifier.CONTROL)
        assertEquals(ModifierState.ARMED, controller.rightOption)
    }

    @Test
    fun controlCIgnoresArmedModifiersButSpendsThem() {
        controller.tapModifier(SessionKeyboardController.Modifier.LEFT_OPTION)
        controller.sendControlC()
        controller.sendText("x")
        assertEquals(listOf(text("c", mods(control = true)), text("x")), sent)
    }

    @Test
    fun aLiteralCarriesNoModifiersAndSpendsNothing() {
        controller.tapModifier(SessionKeyboardController.Modifier.CONTROL)
        controller.sendLiteral("ls -l")
        assertEquals(listOf(text("ls -l")), sent)
        assertEquals(ModifierState.ARMED, controller.control)
    }

    @Test
    fun hardwareModifiersAddToStickyOnes() {
        controller.tapModifier(SessionKeyboardController.Modifier.CONTROL)
        controller.sendHardware(CompanionKeyEvent.Key.Text("a"), mods(shift = true, right = true))
        assertEquals(listOf(text("a", mods(control = true, shift = true, right = true))), sent)
        assertEquals(ModifierState.OFF, controller.control)
    }

    @Test
    fun emptyTextSendsNothing() {
        controller.sendText("")
        controller.sendLiteral("")
        assertEquals(emptyList<CompanionKeyEvent>(), sent)
    }

    @Test
    fun resetClearsEverything() {
        controller.lockModifier(SessionKeyboardController.Modifier.CONTROL)
        controller.tapModifier(SessionKeyboardController.Modifier.RIGHT_OPTION)
        controller.toggleExpanded()
        controller.reset()
        assertEquals(ModifierState.OFF, controller.control)
        assertEquals(ModifierState.OFF, controller.rightOption)
        assertFalse(controller.expanded)
    }
}
