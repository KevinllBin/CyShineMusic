package com.cyshine.apple_music_stream

import kotlinx.coroutines.runBlocking
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/** Opt-in integration probe. The card is read from disk and never printed. */
class AppleLiveStreamTest {
    @Test fun realAacAndAlacDecryptRemuxAndServeByteRangeSeeks() = runBlocking {
        val cardPath = System.getProperty("appleMusicTestCardFile")
        assumeTrue(cardPath != null)
        val card = File(requireNotNull(cardPath)).readText().trim()
        val output = File(requireNotNull(System.getProperty("appleMusicTestOutputDir"))).apply { mkdirs() }
        for (quality in listOf("320k", "flac", "hires")) {
            val songId = if (quality == "hires") "635770202" else "1721450037"
            val body = JSONObject().put("platform", "apple").put("musicId", songId)
                .put("quality", quality).put("authst", card).toString()
                .toRequestBody("application/json".toMediaType())
            val request = Request.Builder().url("https://c.wwwweb.top/app/getUrl").post(body).build()
            val media = JSONObject(appleCredentialHttpClient.newCall(request).awaitBody())
            assertEquals("getUrl $quality", 200, media.optInt("code"))
            val started = System.currentTimeMillis()
            val prepared = AppleTrackPreparer().prepare(media.getString("url"), media.getString("adamId"),
                media.optString("keyEndpoint", "/music/key"), card)
            val reader = AppleVirtualTrackReader(prepared)
            val server = AppleStreamServer()
            try {
                val id = "live-test-session-01234567890123456789"
                server.tracks[id] = reader
                server.start(60_000, true)
                val url = "http://127.0.0.1:${server.listeningPort}/$id.m4a"
                val file = File(output, "apple-$quality.m4a")
                URL(url).openStream().use { input -> file.outputStream().use { input.copyTo(it) } }
                assertEquals(reader.size, file.length())
                assertEquals("ftyp", String(file.inputStream().use { it.readNBytes(8) }, 4, 4))
                for (offset in listOf(0L, reader.size / 2, reader.size - 101)) {
                    val connection = URL(url).openConnection() as HttpURLConnection
                    connection.setRequestProperty("Range", "bytes=$offset-${offset + 100}")
                    try {
                        assertEquals(206, connection.responseCode)
                        val bytes = connection.inputStream.use { it.readBytes() }
                        val expected = ByteArray(101)
                        java.io.RandomAccessFile(file, "r").use { it.seek(offset); it.readFully(expected) }
                        assertArrayEquals(expected, bytes)
                    } finally { connection.disconnect() }
                }
                println("Apple probe quality=$quality codec=${prepared.init.metadata.codec} bytes=${reader.size} elapsedMs=${System.currentTimeMillis() - started}")
            } finally {
                server.stop()
                reader.close()
            }
        }
    }
}
