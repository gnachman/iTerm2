package com.googlecode.iterm2.companion.app.identity

/** An in-memory [SecretStorage] that records deletes and can make an account unreadable. */
internal class FakeSecretStorage : SecretStorage {
    val items = mutableMapOf<String, ByteArray>()
    val unreadable = mutableSetOf<String>()
    var writes = 0

    override fun load(account: String): ByteArray? {
        if (account in unreadable) throw UnreadableSecretException(account, RuntimeException("keystore"))
        return items[account]
    }

    override fun store(account: String, value: ByteArray) {
        writes += 1
        items[account] = value
    }

    val deleted = mutableListOf<String>()

    override fun delete(account: String) {
        deleted += account
        items.remove(account)
        unreadable.remove(account)
    }
}
