package com.googlecode.iterm2.companion.app.model

import com.googlecode.iterm2.companion.app.model.MacAlertTracker.CardState
import com.googlecode.iterm2.companion.app.model.MacAlertTracker.Presentation
import com.googlecode.iterm2.companion.wire.CompanionMacStatus
import com.googlecode.iterm2.companion.wire.CompanionModalAlert
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class MacAlertTrackerTest {
    private fun alert(id: String, offered: Boolean = true, sessions: List<String> = emptyList()) = CompanionModalAlert(
        id = id,
        heading = "Heading $id",
        buttons = listOf(CompanionModalAlert.Button("OK", offered = offered), CompanionModalAlert.Button("Cancel")),
        sessionGuids = sessions,
    )

    private fun blocking(vararg alerts: CompanionModalAlert) = CompanionMacStatus(alerts.toList(), mainBlocked = true)

    @Test
    fun theTopAlertIsTheLastOneReported() {
        val tracker = MacAlertTracker()
        tracker.apply(blocking(alert("a"), alert("b")))
        assertEquals("b", (tracker.presentation(null) as Presentation.Card).alert.id)
        assertNull(tracker.beginAnswer("a", 0))
    }

    @Test
    fun aRejectedAnswerTellsTheUserToAnswerOnTheMacUntilTheStatusChanges() {
        val tracker = MacAlertTracker()
        val status = blocking(alert("a"))
        tracker.apply(status)
        assertNotNull(tracker.beginAnswer("a", 0))
        assertEquals(CardState.SENDING, (tracker.presentation(null) as Presentation.Card).state)
        tracker.macRejected("a")
        assertEquals(CardState.ANSWER_ON_MAC, (tracker.presentation(null) as Presentation.Card).state)
        tracker.apply(status)
        assertEquals(CardState.ANSWER_ON_MAC, (tracker.presentation(null) as Presentation.Card).state)
        tracker.apply(status.copy(mainBlocked = false))
        tracker.open("a")
        assertEquals(CardState.READY, (tracker.presentation(null) as Presentation.Card).state)
    }

    @Test
    fun aTimedOutAnswerGivesTheButtonsBackButOnlyForTheLatestAnswer() {
        val tracker = MacAlertTracker()
        tracker.apply(blocking(alert("a")))
        val first = tracker.beginAnswer("a", 0)!!
        tracker.answerTimedOut("a", first)
        val second = tracker.beginAnswer("a", 0)!!
        tracker.answerTimedOut("a", first)
        assertEquals(CardState.SENDING, (tracker.presentation(null) as Presentation.Card).state)
        tracker.answerTimedOut("a", second)
        assertEquals(CardState.READY, (tracker.presentation(null) as Presentation.Card).state)
    }

    @Test
    fun notNowSetsTheAlertAsideBehindThePill() {
        val tracker = MacAlertTracker()
        tracker.apply(blocking(alert("a")))
        tracker.dismiss("a")
        assertEquals(Presentation.Pill(alert("a")), tracker.presentation(null))
        tracker.open("a")
        assertEquals(CardState.READY, (tracker.presentation(null) as Presentation.Card).state)
    }

    @Test
    fun aNonBlockingAlertInterruptsOnlyTheSessionItIsAbout() {
        val tracker = MacAlertTracker()
        tracker.apply(CompanionMacStatus(listOf(alert("a", sessions = listOf("s1"))), mainBlocked = false))
        assertEquals(Presentation.Pill(alert("a", sessions = listOf("s1"))), tracker.presentation(null))
        assertEquals("a", (tracker.presentation("s1") as Presentation.Card).alert.id)
    }

    @Test
    fun buttonsNotOfferedRemotelyCannotBePressed() {
        val tracker = MacAlertTracker()
        tracker.apply(blocking(alert("a", offered = false)))
        assertNull(tracker.beginAnswer("a", 0))
        assertNotNull(tracker.beginAnswer("a", 1))
    }

    @Test
    fun integersAreClampedAndNonNumbersFallBack() {
        val input = CompanionModalAlert.Input("n", kind = CompanionModalAlert.Input.INTEGER_KIND, value = "5", minimum = 1, maximum = 10)
        assertEquals("10", MacAlertTracker.valueToSend(input, "99"))
        assertEquals("1", MacAlertTracker.valueToSend(input, "-3"))
        assertEquals("7", MacAlertTracker.valueToSend(input, " 7 "))
        assertEquals("5", MacAlertTracker.valueToSend(input, "7x"))
        assertEquals("5", MacAlertTracker.valueToSend(input, "99999999999999999999"))
        assertEquals("hello", MacAlertTracker.valueToSend(CompanionModalAlert.Input("t"), "hello"))
    }

    @Test
    fun onlyTheAlertsOwnInputsAreSentAndBlankSecretsAreLeftAlone() {
        val alert = CompanionModalAlert(
            id = "a",
            inputs = listOf(
                CompanionModalAlert.Input("t"),
                CompanionModalAlert.Input("s", kind = CompanionModalAlert.Input.SECRET_KIND),
                CompanionModalAlert.Input("p", kind = CompanionModalAlert.Input.SECRET_KIND),
            ),
        )
        assertEquals(
            mapOf("t" to "x", "p" to "pw"),
            MacAlertTracker.valuesToSend(alert, mapOf("t" to "x", "s" to "", "p" to "pw", "other" to "y")),
        )
    }
}
