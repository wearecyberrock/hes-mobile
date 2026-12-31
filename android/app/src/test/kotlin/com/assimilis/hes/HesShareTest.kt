package com.assimilis.hes

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.PipedInputStream
import java.io.PipedOutputStream
import java.nio.file.Files
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class HesShareTest {
    private fun pipe() = PipedInputStream(1 shl 20).let { it to PipedOutputStream(it) }

    private class Run(val sent: Result<Unit>, val took: Result<List<File>>, val codes: List<String>)

    private fun run(files: List<File>, dir: File, senderYes: Boolean = true, receiverYes: Boolean = true, names: List<String> = files.map { it.name }, flip: Int = -1): Run {
        val (aIn, aOut) = pipe()
        val (bIn, bOut) = pipe()
        val codes = java.util.Collections.synchronizedList(ArrayList<String>())
        var n = 0
        val dirty = object : java.io.OutputStream() { // changes one byte on the way
            override fun write(b: Int) = aOut.write(if (n++ == flip) b xor 1 else b)
            override fun flush() = aOut.flush()
            override fun close() = aOut.close()
        }
        val pool = Executors.newFixedThreadPool(2)
        val s = pool.submit(Callable { runCatching { ShareFlow.give(ShareWire(bIn, if (flip < 0) aOut else dirty, true), "manifest", files, { e, t -> if (e == "code") codes += t }, { senderYes }) }.also { if (it.isFailure) aOut.close() } })
        val r = pool.submit(Callable { runCatching { ShareFlow.take(ShareWire(aIn, bOut, false), dir, { names }, { e, t -> if (e == "code") codes += t }, { receiverYes }) }.also { if (it.isFailure) bOut.close() } })
        val out = Run(s.get(20, TimeUnit.SECONDS), r.get(20, TimeUnit.SECONDS), codes)
        pool.shutdownNow()
        return out
    }

    private fun temp() = Files.createTempDirectory("hes").toFile()

    @Test fun filesArriveWholeAndBothSeeTheSameCode() {
        val d = temp()
        val a = File(d, "song.mp3").apply { writeBytes(ByteArray(300_000) { (it * 31).toByte() }) }
        val b = File(d, "empty.txt").apply { writeText("") }
        val r = run(listOf(a, b), File(d, "in"))
        r.sent.getOrThrow()
        val got = r.took.getOrThrow()
        assertArrayEquals(a.readBytes(), got[0].readBytes())
        assertEquals(0L, got[1].length())
        assertEquals(2, r.codes.size)
        assertEquals(r.codes[0], r.codes[1])
        assertTrue(r.codes[0].matches(Regex("\\d{6}")))
    }

    @Test fun aNoOnEitherSideSendsNothing() {
        val d = temp()
        val a = File(d, "x.txt").apply { writeText("secret") }
        for ((s, r) in listOf(false to true, true to false)) {
            val out = run(listOf(a), File(d, "in"), senderYes = s, receiverYes = r)
            assertTrue(out.sent.isFailure && out.took.isFailure)
            assertTrue(File(d, "in").list().isNullOrEmpty())
        }
    }

    @Test fun aChangedByteOrAnExtraFileStopsItAndLeavesNothing() {
        val d = temp()
        val a = File(d, "x.bin").apply { writeBytes(ByteArray(200_000)) }
        assertTrue(run(listOf(a), File(d, "in"), flip = 100_000).took.isFailure)
        assertTrue(File(d, "in").list().isNullOrEmpty())
        assertTrue(run(listOf(a, a), File(d, "in"), names = listOf("one")).took.isFailure)
        assertTrue(File(d, "in").list().isNullOrEmpty())
    }

    @Test fun aNameCannotLeaveTheFolder() {
        assertEquals("passwd", ShareWire.safeName("../../etc/passwd"))
        assertEquals("bashrc", ShareWire.safeName(".bashrc"))
        assertEquals("a_b.txt", ShareWire.safeName("C:\\x\\a:b.txt"))
        assertEquals("file", ShareWire.safeName("../"))
    }
}
