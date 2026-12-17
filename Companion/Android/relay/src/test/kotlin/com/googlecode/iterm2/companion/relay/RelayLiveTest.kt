package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.noise.NoiseChannel
import com.googlecode.iterm2.companion.core.noise.NoiseHandshake
import com.googlecode.iterm2.companion.core.noise.NoiseKeyPair
import com.googlecode.iterm2.companion.core.noise.NoiseRole
import com.googlecode.iterm2.companion.core.pairing.PairingCode
import com.googlecode.iterm2.companion.core.pairing.PairingConfirmation
import com.googlecode.iterm2.companion.core.pairing.PairingSAS
import com.googlecode.iterm2.companion.core.pairing.RelayJoin
import com.googlecode.iterm2.companion.core.pairing.RelayRoom
import com.googlecode.iterm2.companion.core.toHex
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import java.security.SecureRandom

/**
 * End to end against a real relay Worker running locally in open mode
 * (ATTEST_REQUIRED=false): a Kotlin “mac” and a Kotlin “phone” meet in a room,
 * run Noise XK through the splice, exchange frames, register a verifier, then
 * reconnect with signed joins. Mirrors RelayLiveTests.swift.
 *
 * Skipped unless an origin is given. Run tools/run_relay_live.sh, which starts
 * `wrangler dev` and passes it, or with a relay already running:
 *   ./gradlew :relay:liveTest -PrelayTestOrigin=http://127.0.0.1:8787
 * The relay's RELAY_ORIGIN var must equal that origin, because joins are signed over it.
 */
class RelayLiveTest {
    private lateinit var origin: String
    private val random = SecureRandom()

    @Before
    fun setUp() {
        val configured = System.getProperty("relay.test.origin")?.ifEmpty { null } ?: System.getenv("RELAY_TEST_ORIGIN")
        assumeTrue("Set -PrelayTestOrigin (and run the relay Worker) to run the live relay test", configured != null)
        origin = configured!!
    }

    private inner class Pairing {
        val macStatic = NoiseKeyPair.generate()
        val phoneStatic = NoiseKeyPair.generate()
        val pairingID = ByteArray(8).also { random.nextBytes(it) }.toHex()
        val roomName = RelayRoom.name(macStatic.publicKey, pairingID)
        val code = PairingCode(macStatic.publicKey, pairingID, relayOrigin = origin)
        val prologue = code.handshakePrologue()
        val rendezvous = PairingRendezvous(pairingID)
        val roomSecret = ByteArray(32).also { random.nextBytes(it) }
    }

    private class Session(val mac: NoiseChannel, val phone: NoiseChannel, val phoneTransport: RelayTransport)

    /**
     * One pairing cycle: the mac parks, the phone joins once it has (or the
     * relay would refuse it with “mac offline”), and both run the Noise
     * handshake concurrently, since the mac's accept waits for the phone's first frame.
     */
    private suspend fun connect(pairing: Pairing, roomSecret: ByteArray?): Session = coroutineScope {
        val macProof: RelayJoinProof? = roomSecret?.let { secret ->
            { challenge, room -> CompanionTransports.signedProof(RelayJoin.Role.MAC, challenge, room, origin, secret) }
        }
        val listener = TestMacListener(origin, pairing.roomName, macProof)
        val parked = CompletableDeferred<Unit>()
        val mac = async {
            val transport = listener.accept { parked.complete(Unit) }
            NoiseHandshake.perform(NoiseRole.RESPONDER, transport, pairing.macStatic, null, pairing.prologue)
        }
        parked.await()
        val connector = CompanionTransports.connector(pairing.code, roomSecret = { roomSecret })
        val phoneTransport = connector.connect(pairing.rendezvous, 15_000)
        val phone = NoiseHandshake.perform(
            NoiseRole.INITIATOR, phoneTransport, pairing.phoneStatic, pairing.macStatic.publicKey, pairing.prologue,
        )
        Session(mac.await(), phone, phoneTransport)
    }

    private suspend fun exchange(session: Session, label: String) {
        val ping = "$label from the phone".toByteArray()
        session.phone.send(ping)
        assertArrayEquals(ping, session.mac.receive())
        val pong = "$label from the mac".toByteArray()
        session.mac.send(pong)
        assertArrayEquals(pong, session.phone.receive())
    }

    private suspend fun Session.closeBoth() {
        phone.close()
        mac.close()
    }

    @Test
    fun pairRegisterAndReconnectSigned() = blockingTest {
        val pairing = Pairing()

        // The relay is in open mode, which is all Android supports.
        assertEquals(
            RelayAttestationSupport.Mode.OPEN,
            RelayAttestationSupport.probe(OkHttpRelayHttpClient(origin), pairing.roomName),
        )

        // 1. Fresh open-mode pairing, with the SAS and the mac's verdict as the apps do it.
        val first = connect(pairing, roomSecret = null)
        assertEquals(PairingSAS.code(first.mac.handshakeHash), PairingSAS.code(first.phone.handshakeHash))
        first.mac.send(PairingConfirmation.ACCEPTED.encoded())
        assertEquals(PairingConfirmation.ACCEPTED, PairingConfirmation.decode(first.phone.receive()))
        exchange(first, "hello over the relay")
        // A frame bigger than one Noise message is chunked and reassembled.
        val big = ByteArray(200_000) { it.toByte() }
        first.phone.send(big)
        assertArrayEquals(big, first.mac.receive())

        // 2. Register the verifier with the token admission minted.
        val token = first.phoneTransport.registrationToken
        assertNotNull("phone admission mints a registration token", token)
        assertEquals(
            RelayVerifierRegistration.Outcome.Registered,
            RelayVerifierRegistration.register(pairing.roomSecret, token!!, origin, pairing.roomName),
        )
        // A retry whose first reply was lost is told it is already done.
        assertEquals(
            RelayVerifierRegistration.Outcome.AlreadyRegistered,
            RelayVerifierRegistration.register(pairing.roomSecret, token, origin, pairing.roomName),
        )
        first.closeBoth()

        // 3. Both sides reconnect with signed joins.
        val second = connect(pairing, pairing.roomSecret)
        exchange(second, "signed reconnect")
        second.closeBoth()

        // 4. An unsigned phone join is now refused. Park a signed mac first so the
        //    refusal is the signature gate, not “mac offline”.
        coroutineScope {
            val listener = TestMacListener(origin, pairing.roomName, joinProof = { challenge, room ->
                CompanionTransports.signedProof(RelayJoin.Role.MAC, challenge, room, origin, pairing.roomSecret)
            })
            val parked = CompletableDeferred<Unit>()
            val mac = async {
                try {
                    listener.accept { parked.complete(Unit) }
                } catch (_: TransportException) {
                    null
                }
            }
            parked.await()
            try {
                CompanionTransports.connector(pairing.code).connect(pairing.rendezvous, 15_000)
                fail("an unsigned join must be refused in an established room")
            } catch (e: TransportException.ConnectionFailed) {
                assertEquals("signature required", RelayAdmissionRefusal.relayError(e))
            }
            listener.stop()
            mac.await()
        }

        // 5. Unpair: delete the room. Deleting again finds it gone, which is also success.
        assertTrue(RelayRoomDeleter(origin).deleteRoom(pairing.roomName, pairing.roomSecret))
        assertTrue(RelayRoomDeleter(origin).deleteRoom(pairing.roomName, pairing.roomSecret))
    }

    @Test
    fun thePhoneIsRefusedUntilTheMacParks() = blockingTest {
        val pairing = Pairing()
        try {
            CompanionTransports.connector(pairing.code).connect(pairing.rendezvous, 15_000)
            fail("expected “mac offline”")
        } catch (e: TransportException.ConnectionFailed) {
            assertEquals("mac offline", RelayAdmissionRefusal.relayError(e))
        }
        val session = connect(pairing, roomSecret = null)
        exchange(session, "mac is up now")
        session.closeBoth()
    }

    @Test
    fun theMacLearnsWhenThePhoneGoesAway() = blockingTest {
        val pairing = Pairing()
        val session = connect(pairing, roomSecret = null)
        exchange(session, "before the phone leaves")
        session.phone.close()
        // The relay closes the mac's side (“peer gone”), which must end its receive.
        try {
            session.mac.receive()
            fail("expected the mac's connection to end")
        } catch (_: TransportException.Closed) {
        }
    }

    /**
     * A relay that requires App Attest (the hosted default) is recognized both
     * by the probe and by the refusal of an unticketed join, so the app can say
     * Android does not support it. Needs a second relay: -PrelayTestAttestedOrigin.
     */
    @Test
    fun anAttestedRelayIsRecognized() = blockingTest {
        val attested = System.getProperty("relay.test.attestedOrigin")?.ifEmpty { null }
        assumeTrue("Set -PrelayTestAttestedOrigin to check an attested relay", attested != null)
        val macStatic = NoiseKeyPair.generate()
        val pairingID = ByteArray(8).also { random.nextBytes(it) }.toHex()
        val roomName = RelayRoom.name(macStatic.publicKey, pairingID)
        assertEquals(
            RelayAttestationSupport.Mode.ATTESTATION_REQUIRED,
            RelayAttestationSupport.probe(OkHttpRelayHttpClient(attested!!), roomName),
        )
        val code = PairingCode(macStatic.publicKey, pairingID, relayOrigin = attested)
        try {
            CompanionTransports.connector(code).connect(PairingRendezvous(pairingID), 15_000)
            fail("an attested relay must refuse a join with no ticket")
        } catch (e: TransportException.ConnectionFailed) {
            assertTrue(e.reason, RelayAttestationSupport.isAttestationRequired(e))
        }
    }
}
