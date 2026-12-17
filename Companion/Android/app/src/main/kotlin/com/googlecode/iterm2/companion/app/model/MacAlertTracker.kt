package com.googlecode.iterm2.companion.app.model

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.googlecode.iterm2.companion.wire.CompanionMacStatus
import com.googlecode.iterm2.companion.wire.CompanionModalAlert

/**
 * What the phone knows about the Mac's modal alerts and the answers it sent,
 * ported from the iOS AppModel. Only the alert in front on the Mac (the last
 * one reported) can be answered. Main thread only.
 */
class MacAlertTracker {
    sealed interface Presentation {
        data object None : Presentation

        /** The full card, in front of everything. */
        data class Card(val alert: CompanionModalAlert, val state: CardState) : Presentation

        /** A compact reminder that opens the card. */
        data class Pill(val alert: CompanionModalAlert) : Presentation
    }

    enum class CardState { READY, SENDING, ANSWER_ON_MAC }

    var status by mutableStateOf(CompanionMacStatus())
        private set
    private var answeringAlertID by mutableStateOf<String?>(null)
    private var rejectedAlertID by mutableStateOf<String?>(null)
    private var dismissedAlertIDs by mutableStateOf<Set<String>>(emptySet())
    private var openedAlertIDs by mutableStateOf<Set<String>>(emptySet())
    private var answerCount = 0

    val topAlert: CompanionModalAlert? get() = status.modalAlerts.lastOrNull()

    /**
     * An alert interrupts when it is what stops the Mac from serving this
     * phone, or when it is about the session on screen. Otherwise it waits
     * behind the pill until asked for, as does one the user set aside.
     */
    fun presentation(viewedSessionGuid: String?): Presentation {
        val alert = topAlert ?: return Presentation.None
        val blocksTheMac = alert.isAppModal && status.mainBlocked
        val aboutViewedSession = viewedSessionGuid != null && viewedSessionGuid in alert.sessionGuids
        val showCard = alert.id in openedAlertIDs ||
            ((blocksTheMac || aboutViewedSession) && alert.id !in dismissedAlertIDs)
        if (!showCard) return Presentation.Pill(alert)
        val state = when (alert.id) {
            rejectedAlertID -> CardState.ANSWER_ON_MAC
            answeringAlertID -> CardState.SENDING
            else -> CardState.READY
        }
        return Presentation.Card(alert, state)
    }

    /**
     * A new status from the Mac, or [fromMac] false when the connection ended:
     * then what the user chose for each alert is kept, since the same alerts
     * usually come back after the reconnect.
     */
    fun apply(newStatus: CompanionMacStatus, fromMac: Boolean = true) {
        val changed = newStatus != status
        status = newStatus
        val ids = newStatus.modalAlerts.mapTo(HashSet()) { it.id }
        if (fromMac) {
            dismissedAlertIDs = dismissedAlertIDs intersect ids
            openedAlertIDs = openedAlertIDs intersect ids
        }
        if (answeringAlertID != null && answeringAlertID !in ids) answeringAlertID = null
        // A rejection stands while the Mac repeats exactly the same status; any change may have cleared the way.
        if (changed) rejectedAlertID = null
    }

    /**
     * Records an answer about to be sent for the top alert and returns its
     * number for [answerTimedOut], or null when the alert cannot be answered now.
     */
    fun beginAnswer(alertID: String, buttonIndex: Int): Int? {
        val alert = topAlert ?: return null
        if (alert.id != alertID || answeringAlertID == alertID || rejectedAlertID == alertID) return null
        if (alert.buttons.getOrNull(buttonIndex)?.offered != true) return null
        answeringAlertID = alertID
        answerCount += 1
        return answerCount
    }

    /** The send failed, or the Mac neither acted nor rejected in time: give the buttons back. */
    fun answerTimedOut(alertID: String, answer: Int) {
        if (answeringAlertID == alertID && answer == answerCount) answeringAlertID = null
    }

    fun macRejected(alertID: String) {
        if (topAlert?.id != alertID) return
        answeringAlertID = null
        rejectedAlertID = alertID
    }

    /** “Not now”: set the alert aside behind the pill. */
    fun dismiss(alertID: String) {
        dismissedAlertIDs = dismissedAlertIDs + alertID
        openedAlertIDs = openedAlertIDs - alertID
    }

    /** The pill was tapped. */
    fun open(alertID: String) {
        dismissedAlertIDs = dismissedAlertIDs - alertID
        openedAlertIDs = openedAlertIDs + alertID
    }

    companion object {
        /**
         * Only the inputs [alert] has, each in a form the Mac accepts. A blank
         * secret means “leave it alone”: what it holds on the Mac is never known here.
         */
        fun valuesToSend(alert: CompanionModalAlert, entered: Map<String, String>): Map<String, String> =
            alert.inputs.mapNotNull { input ->
                val value = entered[input.id] ?: return@mapNotNull null
                if (input.kind == CompanionModalAlert.Input.SECRET_KIND && value.isEmpty()) return@mapNotNull null
                input.id to valueToSend(input, value)
            }.toMap()

        /**
         * What to send for one of an alert's inputs. Text goes as typed. A number
         * is clamped to the range the Mac accepts, and anything that is not a
         * whole number falls back to what the Mac's control holds, so a slip of
         * the finger cannot make the Mac refuse the whole answer.
         */
        fun valueToSend(input: CompanionModalAlert.Input, entered: String): String {
            if (input.kind != CompanionModalAlert.Input.INTEGER_KIND) return entered
            val number = entered.trim().toLongOrNull() ?: return input.value
            val lower = input.minimum?.toLong() ?: Int.MIN_VALUE.toLong()
            val upper = maxOf(lower, input.maximum?.toLong() ?: Int.MAX_VALUE.toLong())
            return number.coerceIn(lower, upper).toString()
        }
    }
}
