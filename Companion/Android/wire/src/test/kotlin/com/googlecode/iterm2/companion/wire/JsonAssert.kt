package com.googlecode.iterm2.companion.wire

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.fail

/**
 * Asserts two JSON trees are equivalent: objects compare without regard to key
 * order, and numbers compare by value (Swift writes 2.0 as 2; Kotlin writes 2.0).
 */
fun assertJsonEquivalent(expected: JsonElement, actual: JsonElement, path: String = "$") {
    when (expected) {
        is JsonObject -> {
            if (actual !is JsonObject) fail("$path: expected an object, got $actual")
            actual as JsonObject
            if (expected.keys != actual.keys) {
                fail("$path: keys differ. Expected ${expected.keys.sorted()}, got ${actual.keys.sorted()}")
            }
            for ((key, value) in expected) {
                assertJsonEquivalent(value, actual.getValue(key), "$path.$key")
            }
        }
        is JsonArray -> {
            if (actual !is JsonArray) fail("$path: expected an array, got $actual")
            actual as JsonArray
            if (expected.size != actual.size) fail("$path: expected ${expected.size} elements, got ${actual.size}")
            expected.indices.forEach { assertJsonEquivalent(expected[it], actual[it], "$path[$it]") }
        }
        JsonNull -> if (actual != JsonNull) fail("$path: expected null, got $actual")
        is JsonPrimitive -> {
            if (actual !is JsonPrimitive || actual is JsonNull) fail("$path: expected $expected, got $actual")
            actual as JsonPrimitive
            if (expected.isString || actual.isString) {
                if (expected.isString != actual.isString || expected.content != actual.content) {
                    fail("$path: expected $expected, got $actual")
                }
            } else if (!sameScalar(expected.content, actual.content)) {
                fail("$path: expected $expected, got $actual")
            }
        }
    }
}

private fun sameScalar(a: String, b: String): Boolean {
    if (a == b) return true
    val la = a.toLongOrNull()
    val lb = b.toLongOrNull()
    if (la != null && lb != null) return la == lb
    val ua = a.toULongOrNull()
    val ub = b.toULongOrNull()
    if (ua != null && ub != null) return ua == ub
    val da = a.toDoubleOrNull() ?: return false
    val db = b.toDoubleOrNull() ?: return false
    return da == db
}
