package com.googlecode.iterm2.companion.app.identity

import android.content.Context
import android.content.pm.PackageManager
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.googlecode.iterm2.companion.relay.KeyAttestationService
import com.googlecode.iterm2.companion.relay.RelayAttestationClient
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * Android Key Attestation over AndroidKeyStore: a P-256 signing key whose
 * certificate chain, rooted at Google's attestation root, vouches that it lives
 * in secure hardware of a device running this app. The relay checks that chain
 * before admitting a pairing phone. StrongBox first, where the device has it,
 * else the TEE.
 */
class AndroidKeyAttestation(context: Context) : KeyAttestationService {
    private val hasStrongBox = context.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)

    // Every device this app runs on (API 29 and later) can attest a keystore key.
    override val isSupported: Boolean = true

    override suspend fun generateAttestedKey(alias: String, challenge: ByteArray): List<ByteArray> =
        withContext(Dispatchers.IO) {
            if (hasStrongBox) {
                try {
                    generate(alias, challenge, strongBox = true)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    // StrongBoxUnavailableException, or on some devices a ProviderException or KeyStoreException.
                    BuddyLog.log("StrongBox can’t hold the attested key; using the TEE: $e")
                    generate(alias, challenge, strongBox = false)
                }
            } else {
                generate(alias, challenge, strongBox = false)
            }
            val chain = keyStore().getCertificateChain(alias) ?: error("The keystore returned no certificate chain")
            chain.map { it.encoded }
        }

    override suspend fun sign(alias: String, data: ByteArray): ByteArray? =
        withContext(Dispatchers.IO) {
            val key = keyStore().getKey(alias, null) as? PrivateKey ?: return@withContext null
            Signature.getInstance("SHA256withECDSA").run {
                initSign(key)
                update(data)
                sign()
            }
        }

    override suspend fun hasKey(alias: String): Boolean = withContext(Dispatchers.IO) { keyStore().containsAlias(alias) }

    override suspend fun deleteKey(alias: String) = withContext(Dispatchers.IO) { keyStore().deleteEntry(alias) }

    /** Deletes every attested key, as part of erasing a pairing. */
    fun deleteAll() {
        val store = keyStore()
        store.aliases().toList().filter { it.startsWith(RelayAttestationClient.KEY_ALIAS_PREFIX) }.forEach(store::deleteEntry)
    }

    private fun generate(alias: String, challenge: ByteArray, strongBox: Boolean) {
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setAttestationChallenge(challenge)
            .setIsStrongBoxBacked(strongBox)
            .build()
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, KEYSTORE).run {
            initialize(spec)
            generateKeyPair()
        }
        BuddyLog.log("Attested a relay key in ${if (strongBox) "StrongBox" else "the TEE"}")
    }

    private fun keyStore() = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    private companion object {
        const val KEYSTORE = "AndroidKeyStore"
    }
}
