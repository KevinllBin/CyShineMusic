package com.cyshine.apple_music_stream

import fi.iki.elonen.NanoHTTPD
import kotlinx.coroutines.runBlocking
import java.io.ByteArrayInputStream
import java.io.InputStream
import java.util.concurrent.ConcurrentHashMap

/** Exposes a virtual, decrypted M4A only on loopback, behind an unguessable session ID. */
internal class AppleStreamServer : NanoHTTPD("127.0.0.1", 0) {
    val tracks = ConcurrentHashMap<String, AppleVirtualTrackReader>()

    override fun serve(session: IHTTPSession): Response {
        if (session.method != Method.GET && session.method != Method.HEAD) {
            return newFixedLengthResponse(Response.Status.METHOD_NOT_ALLOWED, MIME_PLAINTEXT, "")
        }
        val id = session.uri.removePrefix("/").removeSuffix(".m4a")
        val reader = tracks[id] ?: return newFixedLengthResponse(Response.Status.NOT_FOUND, MIME_PLAINTEXT, "")
        val size = reader.size
        val rangeHeader = session.headers["range"]
        val range = if (rangeHeader == null) 0L..(size - 1) else parseAppleHttpRange(rangeHeader, size)
        if (range == null) {
            return newFixedLengthResponse(Response.Status.RANGE_NOT_SATISFIABLE, MIME_PLAINTEXT, "").apply {
                addHeader("Content-Range", "bytes */$size")
            }
        }
        val input = if (session.method == Method.HEAD) ByteArrayInputStream(byteArrayOf())
            else VirtualInput(reader, range.first, range.last + 1)
        return newFixedLengthResponse(
            if (rangeHeader == null) Response.Status.OK else Response.Status.PARTIAL_CONTENT,
            "audio/mp4", input, range.last - range.first + 1,
        ).apply {
            addHeader("Accept-Ranges", "bytes")
            addHeader("Cache-Control", "no-store")
            if (rangeHeader != null) addHeader("Content-Range", "bytes ${range.first}-${range.last}/$size")
        }
    }

    private class VirtualInput(
        private val reader: AppleVirtualTrackReader,
        private var position: Long,
        private val end: Long,
    ) : InputStream() {
        private var closed = false
        private var chunk = byteArrayOf()
        private var offset = 0
        override fun read(): Int {
            val data = ByteArray(1)
            return if (read(data, 0, 1) < 0) -1 else data[0].toInt() and 255
        }
        override fun read(buffer: ByteArray, start: Int, length: Int): Int {
            if (length == 0) return 0
            if (closed || position >= end) return -1
            if (offset == chunk.size) {
                chunk = runBlocking { reader.read(position, minOf(256 * 1024L, end - position).toInt()) }
                offset = 0
            }
            val count = minOf(length, chunk.size - offset)
            if (count == 0) return -1
            chunk.copyInto(buffer, start, offset, offset + count)
            offset += count
            position += count
            return count
        }
        override fun close() { closed = true; chunk = byteArrayOf(); offset = 0 }
    }
}

internal fun parseAppleHttpRange(header: String, size: Long): LongRange? {
    if (size <= 0) return null
    val match = Regex("bytes=(\\d*)-(\\d*)").matchEntire(header.trim()) ?: return null
    val (first, last) = match.destructured
    if (first.isEmpty()) {
        val suffix = last.toLongOrNull()?.takeIf { it > 0 } ?: return null
        return maxOf(0, size - suffix)..(size - 1)
    }
    val start = first.toLongOrNull()?.takeIf { it in 0 until size } ?: return null
    val end = if (last.isEmpty()) size - 1 else last.toLongOrNull() ?: return null
    if (end < start) return null
    return start..minOf(end, size - 1)
}
