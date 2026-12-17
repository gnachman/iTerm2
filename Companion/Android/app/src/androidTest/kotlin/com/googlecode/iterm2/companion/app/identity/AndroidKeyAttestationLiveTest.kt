package com.googlecode.iterm2.companion.app.identity

import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.googlecode.iterm2.companion.core.base64ToBytesOrNull
import com.googlecode.iterm2.companion.core.pairing.RelayRoom
import com.googlecode.iterm2.companion.core.toHex
import com.googlecode.iterm2.companion.relay.RelayAttestationClient
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.security.SecureRandom
import java.security.Signature
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Base64

/**
 * Key attestation on a real keystore against a real relay: the relay accepts the
 * chain and hands out a ticket, and the registration signature verifies against
 * the attested key. Admission with the ticket and /register itself need a Mac in
 * the room; the relay's own tests cover them.
 *
 * Skipped unless a relay is named. The relay needs ATTEST_REQUIRED=true,
 * ANDROID_PACKAGE, ANDROID_CERT_DIGESTS with this build's signing digest and, on
 * the emulator, ANDROID_ATTEST_ENV=development plus the root [logsTheAttestationRoot]
 * prints in ANDROID_ATTEST_EXTRA_ROOTS_PEM:
 *   ./gradlew :app:connectedDebugAndroidTest \
 *     -Pandroid.testInstrumentationRunnerArguments.relayOrigin=https://relay.example
 * That uninstalls the app afterward, erasing its pairing. To keep the pairing:
 *   ./gradlew :app:installDebug :app:installDebugAndroidTest
 *   adb shell am instrument -w -e relayOrigin https://relay.example \
 *     com.googlecode.iterm2.companion.test/androidx.test.runner.AndroidJUnitRunner
 */
@RunWith(AndroidJUnit4::class)
class AndroidKeyAttestationLiveTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val service = AndroidKeyAttestation(context)
    private val random = SecureRandom()

    private fun roomName(): String {
        val key = ByteArray(32).also(random::nextBytes)
        return RelayRoom.name(key, ByteArray(8).also(random::nextBytes).toHex())
    }

    /** The aliases this test made; a real pairing's key is left alone. */
    private val aliases = mutableListOf<String>()

    @After
    fun tearDown() = runBlocking {
        aliases.forEach { service.deleteKey(it) }
    }

    /** Prints this device's attestation root, for a development relay's extra roots. Always runs. */
    @Test
    fun logsTheAttestationRoot() = runBlocking<Unit> {
        val alias = RelayAttestationClient.keyAlias("root-probe").also(aliases::add)
        val chain = service.generateAttestedKey(alias, ByteArray(32))
        assertTrue("A chain has a leaf and a root", chain.size >= 2)
        val pem = Base64.getMimeEncoder(64, "\n".toByteArray()).encodeToString(chain.last())
        chain.dropLast(1).forEachIndexed { i, der ->
            Log.i(TAG, "Certificate $i: " + Base64.getEncoder().encodeToString(der))
        }
        Log.i(TAG, "Attestation root:\n-----BEGIN CERTIFICATE-----\n$pem\n-----END CERTIFICATE-----")
    }

    @Test
    fun theRelayAcceptsTheChainAndTheSignatureVerifies() = runBlocking<Unit> {
        val origin = InstrumentationRegistry.getArguments().getString("relayOrigin")
        assumeTrue("Pass relayOrigin to run against a relay", origin != null)
        val room = roomName()
        aliases += RelayAttestationClient.keyAlias(room)
        val client = RelayAttestationClient(origin!!, service)
        assertNotNull("The relay should accept the attestation", client.obtainTicket(room))

        val assertion = client.registerAssertion(room)
        assertNotNull(assertion)
        val leaf = leafCertificate(RelayAttestationClient.keyAlias(room))
        val verified = Signature.getInstance("SHA256withECDSA").run {
            initVerify(leaf.publicKey)
            update(RelayAttestationClient.clientDataHash(assertion!!.challenge, origin))
            verify(assertion.assertion.base64ToBytesOrNull())
        }
        assertTrue("The registration signature should verify against the attested key", verified)
    }

    private fun leafCertificate(alias: String): X509Certificate {
        val store = java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val encoded = store.getCertificate(alias).encoded
        return CertificateFactory.getInstance("X.509").generateCertificate(encoded.inputStream()) as X509Certificate
    }

    private companion object {
        const val TAG = "AttestationLiveTest"
    }
}
