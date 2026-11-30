package com.cyshine.apple_music_stream

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer

class AppleStreamTest {
    @Test fun httpRangesCoverSeeksAndRejectInvalidRequests() {
        assertEquals(0L..99L, parseAppleHttpRange("bytes=0-", 100))
        assertEquals(50L..99L, parseAppleHttpRange("bytes=50-999", 100))
        assertEquals(80L..99L, parseAppleHttpRange("bytes=-20", 100))
        assertNull(parseAppleHttpRange("bytes=100-", 100))
        assertNull(parseAppleHttpRange("bytes=80-20", 100))
        assertNull(parseAppleHttpRange("bytes=0-10,20-30", 100))
        assertNull(parseAppleHttpRange("bytes=-0", 100))
    }

    @Test fun playlistKeepsKeyRotationsAndImplicitByteRanges() {
        val playlist = parseApplePlaylist("https://example.com/audio/track.m3u8", """
            #EXTM3U
            #EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://first",KEYFORMAT="com.apple.streamingkeydelivery"
            #EXT-X-BYTERANGE:100@500
            track.mp4
            #EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://second",KEYFORMAT="com.apple.streamingkeydelivery"
            #EXT-X-BYTERANGE:80
            track.mp4
        """.trimIndent())
        assertEquals("https://example.com/audio/track.mp4", playlist.fileUrl)
        assertEquals(500L, playlist.segments[0].start)
        assertEquals(599L, playlist.segments[0].end)
        assertEquals(600L, playlist.segments[1].start)
        assertEquals(679L, playlist.segments[1].end)
        assertEquals("skd://second", playlist.segments[1].keyUri)
    }

    @Test fun masterPlaylistSelectsTheRequestedCodecAndHonorsInitializationRange() {
        val master = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=256000,CODECS="mp4a.40.2"
            aac/variant.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=1800000,CODECS="alac"
            alac/variant.m3u8
        """.trimIndent()
        val base = "https://example.com/album/master.m3u8"
        assertEquals(
            "https://example.com/album/alac/variant.m3u8",
            selectAppleVariantUrl(base, master, "alac"),
        )
        assertEquals(
            "https://example.com/album/aac/variant.m3u8",
            selectAppleVariantUrl(base, master, "aac"),
        )
        val media = parseApplePlaylist(base, """
            #EXTM3U
            #EXT-X-MAP:URI="track.mp4",BYTERANGE="500@32"
            #EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://first"
            #EXT-X-BYTERANGE:100
            track.mp4
        """.trimIndent())
        assertEquals(32L..531L, media.initialization)
        assertEquals(532L, media.segments.single().start)
        assertEquals(631L, media.segments.single().end)
    }

    @Test fun templateEndpointsAndResponsesStayWithTheirOwnService() {
        val ikun = ApplePlaybackService.IKUN
        val ceru = ApplePlaybackService.CERU
        assertEquals(ceru, ApplePlaybackService.fromWireName("ceru"))
        assertEquals("c.wwwweb.top", ikun.endpoint("/music/key").host)
        assertEquals("source.shiqianjiang.cn", ceru.endpoint("/api/music/key").host)
        assertThrows(IllegalArgumentException::class.java) {
            ceru.endpoint("https://c.wwwweb.top/music/key")
        }
        assertThrows(IllegalArgumentException::class.java) {
            ikun.endpoint("https://source.shiqianjiang.cn/api/music/key")
        }
        val payload = JSONObject().put("fixture", true)
        assertSame(payload, ceru.templateData(payload))
        val wrapped = JSONObject().put("code", 200).put("data", payload)
        assertSame(payload, ikun.templateData(wrapped))
        assertSame(payload, ceru.templateData(wrapped))
    }

    @Test fun mediaDataBoxContainsTheIndexedAudioSamples() {
        val stbl = makeMp4Box("stbl", makeMp4Box("stsd", ByteArray(8)))
        val mdia = makeMp4Box("mdia", makeMp4Box("mdhd", ByteArray(20)), makeMp4Box("minf", stbl))
        val trak = makeMp4Box("trak", makeMp4Box("tkhd", ByteArray(24)), mdia)
        val init = AppleInitSegment(
            ftyp = makeMp4Box("ftyp", "isom".toByteArray(), ByteArray(4)),
            moov = makeMp4Box("moov", makeMp4Box("mvhd", ByteArray(20)), trak),
            trex = emptyMap(),
            ivSize = 0,
            metadata = AppleTrackMetadata(48_000, 1_000, 48_000, 1024),
        )
        val index = AppleTrackIndex(
            sampleSizes = listOf(3, 5, 7),
            sampleDurations = listOf(1024, 1024, 1024),
            fragments = listOf(AppleFragmentSlot(100, 199, 0, 8), AppleFragmentSlot(200, 299, 8, 7)),
            sampleBytes = 15,
            trackDuration = 3072,
        )

        val header = buildAppleTrackHeader(init, index)
        val moov = readMp4Box(header.bytes, init.ftyp.size)
        val mdat = readMp4BoxHeader(header.bytes, moov.end.toInt())
        assertEquals("mdat", mdat.type)
        assertEquals(header.bytes.size, mdat.body)
        assertEquals(header.totalSize, mdat.end)
        assertEquals(index.sampleBytes, mdat.end - mdat.body)

        val payloadStart = mdat.body.toLong()
        assertEquals(listOf(payloadStart, payloadStart + 8), header.fragments.map { it.virtualStart })
        val stco = findMp4Boxes(header.bytes, moov, "stco").single()
        val chunks = ByteBuffer.wrap(header.bytes)
        chunks.position(stco.body + 4)
        val chunkCount = chunks.int
        assertEquals(3, chunkCount)
        assertEquals(
            listOf(payloadStart, payloadStart + 3, payloadStart + 8),
            List(chunkCount) { chunks.int.toLong() },
        )
    }
}
