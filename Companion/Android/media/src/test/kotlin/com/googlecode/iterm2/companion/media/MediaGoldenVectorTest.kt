package com.googlecode.iterm2.companion.media

import com.googlecode.iterm2.companion.core.hex
import com.googlecode.iterm2.companion.core.loadJsonResource
import com.googlecode.iterm2.companion.core.toHex
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * Checks the Kotlin port against vectors the Swift sources generated
 * (tools/generate_media_goldens.sh). Every comparison is exact: bytes match byte
 * for byte, and doubles match bit for bit.
 */
class MediaGoldenVectorTest {
    private val golden = loadJsonResource("golden/media-vectors.json").jsonObject

    private fun JsonObject.str(key: String) = this[key]!!.jsonPrimitive.content

    private fun JsonObject.int(key: String) = this[key]!!.jsonPrimitive.int

    private fun JsonObject.long(key: String) = this[key]!!.jsonPrimitive.long

    private fun JsonObject.double(key: String) = this[key]!!.jsonPrimitive.double

    private fun JsonObject.bool(key: String) = this[key]!!.jsonPrimitive.boolean

    private fun JsonObject.optDouble(key: String): Double? = this[key]?.takeIf { it != JsonNull }?.jsonPrimitive?.double

    private fun JsonObject.optLong(key: String): Long? = this[key]?.takeIf { it != JsonNull }?.jsonPrimitive?.long

    private fun JsonObject.optInt(key: String): Int? = this[key]?.takeIf { it != JsonNull }?.jsonPrimitive?.int

    private fun JsonElement.objects() = jsonArray.map { it.jsonObject }

    private fun section(name: String) = golden[name]!!.objects()

    /** An unsigned 64-bit JSON integer as its raw Long bit pattern. */
    private fun JsonObject.uint64(key: String) = this[key]!!.jsonPrimitive.content.toULong().toLong()

    private fun assertBitEquals(message: String, expected: Double, actual: Double) {
        assertEquals(message, expected.toRawBits(), actual.toRawBits())
    }

    @Test
    fun constants() {
        assertEquals(golden.int("headerSizeV1"), CompanionMediaFrame.HEADER_SIZE_V1)
        assertEquals(golden.int("headerSizeV2"), CompanionMediaFrame.HEADER_SIZE_V2)
        assertEquals(golden.int("mediaMarker"), CompanionFrameChannel.MEDIA_MARKER.toInt())
        assertEquals(golden.int("nalLengthSize"), CompanionHEVCFraming.NAL_LENGTH_SIZE)
    }

    @Test
    fun mediaFramesEncodeAndDecode() {
        val vectors = section("mediaFrames")
        assertTrue(vectors.size >= 16)
        for (v in vectors) {
            val name = v.str("name")
            val frame = CompanionMediaFrame(
                streamId = v.long("streamID"),
                sequence = v.long("sequence"),
                ptsMilliseconds = v.uint64("ptsMilliseconds"),
                flags = CompanionMediaFrame.Flags(v.int("flags")),
                payload = hex(v.str("payload")),
                generationId = v.long("generationId"),
                liveTop = v.long("liveTop"),
            )
            assertEquals(name, v.str("encoded"), frame.encoded(v.int("version")).toHex())

            val decoded = CompanionMediaFrame.decode(hex(v.str("encoded")))
            assertEquals(name, frame.streamId, decoded.streamId)
            assertEquals(name, frame.sequence, decoded.sequence)
            assertEquals(name, frame.ptsMilliseconds, decoded.ptsMilliseconds)
            assertEquals(name, frame.flags, decoded.flags)
            assertEquals(name, v.str("payload"), decoded.payload.toHex())
            assertEquals(name, v.long("decodedGenerationId"), decoded.generationId)
            assertEquals(name, v.long("decodedLiveTop"), decoded.liveTop)
        }
    }

    @Test
    fun mediaFrameErrors() {
        for (v in section("mediaFrameErrors")) {
            val name = v.str("name")
            try {
                CompanionMediaFrame.decode(hex(v.str("encoded")))
                fail("$name should not decode")
            } catch (e: MediaFrameDecodeException) {
                when (v.str("error")) {
                    "truncated" -> assertTrue(name, e is MediaFrameDecodeException.Truncated)
                    "unsupportedVersion" -> {
                        assertTrue(name, e is MediaFrameDecodeException.UnsupportedVersion)
                        assertEquals(name, v.int("version"), (e as MediaFrameDecodeException.UnsupportedVersion).version)
                    }
                    "payloadLengthMismatch" -> {
                        assertTrue(name, e is MediaFrameDecodeException.PayloadLengthMismatch)
                        e as MediaFrameDecodeException.PayloadLengthMismatch
                        assertEquals(name, v.long("declared"), e.declared)
                        assertEquals(name, v.int("actual"), e.actual)
                    }
                    else -> fail("unknown error ${v.str("error")}")
                }
            }
        }
    }

    @Test
    fun parameterSets() {
        for (v in section("parameterSets")) {
            val sets = v["sets"]!!.jsonArray.map { hex(it.jsonPrimitive.content) }
            assertEquals(v.str("name"), v.str("blob"), CompanionHEVCFraming.encodeParameterSets(sets).toHex())
            assertEquals(
                v.str("name"),
                sets.map { it.toHex() },
                CompanionHEVCFraming.decodeParameterSets(hex(v.str("blob"))).map { it.toHex() },
            )
        }
        for (v in section("parameterSetErrors")) {
            assertEquals("truncated", v.str("error"))
            try {
                CompanionHEVCFraming.decodeParameterSets(hex(v.str("data")))
                fail("${v.str("name")} should not decode")
            } catch (_: FramingException.Truncated) {
            }
        }
    }

    @Test
    fun accessUnits() {
        for (v in section("accessUnits")) {
            val nalUnits = v["nalUnits"]!!.jsonArray.map { hex(it.jsonPrimitive.content) }
            assertEquals(v.str("name"), v.str("avcc"), CompanionHEVCFraming.encodeAccessUnit(nalUnits).toHex())
            assertEquals(
                v.str("name"),
                nalUnits.map { it.toHex() },
                CompanionHEVCFraming.decodeAccessUnit(hex(v.str("avcc"))).map { it.toHex() },
            )
        }
        for (v in section("accessUnitErrors")) {
            assertEquals("truncated", v.str("error"))
            try {
                CompanionHEVCFraming.decodeAccessUnit(hex(v.str("data")))
                fail("${v.str("name")} should not decode")
            } catch (_: FramingException.Truncated) {
            }
        }
    }

    @Test
    fun frameChannel() {
        for (v in section("frameChannel")) {
            val name = v.str("name")
            val result = CompanionFrameChannel.classify(hex(v.str("frame")))
            when (v.str("kind")) {
                "none" -> assertNull(name, result)
                "media" -> {
                    assertTrue(name, result is CompanionFrameChannel.Inbound.Media)
                    assertEquals(name, v.str("bytes"), result!!.bytes.toHex())
                }
                "control" -> {
                    assertTrue(name, result is CompanionFrameChannel.Inbound.Control)
                    assertEquals(name, v.str("bytes"), result!!.bytes.toHex())
                }
                else -> fail("unknown kind")
            }
        }
        for (v in section("frameMedia")) {
            assertEquals(v.str("framed"), CompanionFrameChannel.frameMedia(hex(v.str("payload"))).toHex())
        }
    }

    private val touch = golden["touch"]!!.jsonObject

    private val mappers = touch["mappers"]!!.objects().map { m ->
        val edges = m["rowEdges"]!!.objects().associate { e ->
            e.long("absLine") to e["edges"]!!.jsonArray.map { it.jsonPrimitive.double }
        }
        CompanionTouchMapper(
            imageSize = SizeD(m.double("imageWidth"), m.double("imageHeight")),
            cellGeometry = CompanionCellGeometry(
                cellWidth = m.double("cellWidth"),
                cellHeight = m.double("cellHeight"),
                leftMargin = m.double("leftMargin"),
                topMargin = m.double("topMargin"),
            ),
            columns = m.int("columns"),
            rows = m.int("rows"),
            liveTop = m.long("liveTop"),
            rowEdges = { edges[it] },
        )
    }

    private fun JsonObject.viewSize() = SizeD(double("viewWidth"), double("viewHeight"))

    @Test
    fun touchSelectionPoints() {
        val vectors = touch["selectionPoints"]!!.objects()
        assertTrue(vectors.size > 1000)
        for (v in vectors) {
            val point = PointD(v.double("viewX"), v.double("viewY"))
            val result = mappers[v.int("mapper")].selectionPoint(point, v.viewSize())
            assertEquals("$v", CompanionSelectionPoint(v.long("absLine"), v.int("column")), result)
        }
    }

    @Test
    fun touchContentRects() {
        for (v in touch["contentRects"]!!.objects()) {
            val rect = mappers[v.int("mapper")].contentRect(v.viewSize())
            assertBitEquals("$v", v.double("x"), rect.x)
            assertBitEquals("$v", v.double("y"), rect.y)
            assertBitEquals("$v", v.double("width"), rect.width)
            assertBitEquals("$v", v.double("height"), rect.height)
        }
    }

    @Test
    fun touchImagePoints() {
        for (v in touch["imagePoints"]!!.objects()) {
            val imageSize = SizeD(v.double("imageWidth"), v.double("imageHeight"))
            val point = CompanionTouchMapper.imagePoint(PointD(v.double("viewX"), v.double("viewY")), v.viewSize(), imageSize)
            val expectedX = v.optDouble("x")
            if (expectedX == null) {
                assertNull("$v", point)
            } else {
                assertBitEquals("$v", expectedX, point!!.x)
                assertBitEquals("$v", v.optDouble("y")!!, point.y)
            }
            val pixelsPerPoint = CompanionTouchMapper.imagePixelsPerViewPoint(v.viewSize(), imageSize)
            val expectedPixels = v.optDouble("pixelsPerPoint")
            if (expectedPixels == null) {
                assertNull("$v", pixelsPerPoint)
            } else {
                assertBitEquals("$v", expectedPixels, pixelsPerPoint!!)
            }
        }
    }

    @Test
    fun touchViewPoints() {
        for (v in touch["viewPoints"]!!.objects()) {
            val point = mappers[v.int("mapper")].viewPoint(
                column = v.int("column"),
                absLine = v.long("absLine"),
                rightEdge = v.bool("rightEdge"),
                bottomEdge = v.bool("bottomEdge"),
                viewSize = v.viewSize(),
            )
            val expectedX = v.optDouble("x")
            if (expectedX == null) {
                assertNull("$v", point)
            } else {
                assertBitEquals("$v", expectedX, point!!.x)
                assertBitEquals("$v", v.optDouble("y")!!, point.y)
            }
        }
    }

    @Test
    fun touchCellCenters() {
        for (v in touch["cellCenters"]!!.objects()) {
            val center = mappers[v.int("mapper")].cellCenterImagePoint(v.int("column"), v.long("absLine"))
            assertBitEquals("$v", v.double("x"), center.x)
            assertBitEquals("$v", v.double("y"), center.y)
        }
    }

    @Test
    fun rowColumns() {
        for (v in touch["rowColumns"]!!.objects()) {
            val edgesElement = v["edges"]
            val edges = edgesElement?.takeIf { it != JsonNull }?.jsonArray?.map { it.jsonPrimitive.double }
            val columns = CompanionRowColumns(edges)
            for (c in v["xOfColumn"]!!.objects()) {
                assertBitEquals("$edges $c", c.double("x"), columns.x(c.int("column")))
            }
            for (c in v["columnAt"]!!.objects()) {
                assertEquals("$edges $c", c.int("column"), columns.column(c.double("x")))
                assertEquals("$edges $c", c.int("nearestBoundary"), columns.nearestBoundary(c.double("x")))
            }
        }
    }

    @Test
    fun historyWindows() {
        for (v in section("historyWindows")) {
            val window = CompanionHistoryWindow(v.long("firstAbsLine"), v.int("lineCountIn"))
            assertEquals("$v", v.int("lineCount"), window.lineCount)
            assertEquals("$v", v.long("endAbsLine"), window.endAbsLine)
            for (line in v["lines"]!!.objects()) {
                assertEquals("$line", line.bool("contains"), window.contains(line.long("absLine")))
                assertEquals("$line", line.optInt("relative"), window.relativeLine(line.long("absLine")))
            }
            for (pair in v["absForRelative"]!!.jsonArray) {
                val (relative, abs) = pair.jsonArray.map { it.jsonPrimitive.long }
                assertEquals(abs, window.absLine(relative.toInt()))
            }
            for (c in v["clamps"]!!.objects()) {
                val result = window.clamped(c.long("absLine"), c.int("count"))
                val expectedAbs = c.optLong("resultAbsLine")
                if (expectedAbs == null) {
                    assertNull("$c", result)
                } else {
                    assertEquals("$c", CompanionHistoryWindow.Range(expectedAbs, c.optInt("resultCount")!!), result)
                }
            }
        }
    }
}
