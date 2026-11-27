package com.cyshine.apple_music_stream

import kotlinx.coroutines.ensureActive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.io.IOException
import java.net.URI
import kotlin.coroutines.coroutineContext

interface AppleSampleDecryptor : AutoCloseable {
    fun decrypt(sample: ByteArray): ByteArray
}

class PreparedAppleTrack(
    val playlist: ApplePlaylist,
    val init: AppleInitSegment,
    val header: AppleTrackHeader,
    val templates: Map<String, AppleSampleDecryptor>,
) : AutoCloseable {
    val fileUrl: String get() = playlist.fileUrl
    override fun close() = templates.values.toSet().forEach { it.close() }
}

class AppleServiceException(message: String) : IOException(message)

/** Only the IKUN origin receives credentials; CDN requests never carry the card. */
class AppleTrackPreparer(private val ranges: AppleRangeClient = AppleRangeClient()) {
    suspend fun prepare(url: String, adamId: String, keyEndpoint: String, card: String): PreparedAppleTrack {
        val text = sharedAppleHttpClient.newCall(Request.Builder().url(url).build()).awaitBody()
        val playlist = parseApplePlaylist(url, text)
        require(playlist.segments.size <= 2000) { "Apple Music 分片数量过多" }
        val initEnd = playlist.segments.first().start
        require(initEnd in 1..(16L * 1024 * 1024)) { "Apple Music 初始化段无效" }
        val init = parseAppleInitSegment(ranges.fetch(playlist.fileUrl, 0, initEnd - 1))
        val templates = linkedMapOf<String, AppleSampleDecryptor>()
        try {
            val endpoint = URI(ORIGIN).resolve(keyEndpoint)
            require(endpoint.scheme == "https" && endpoint.host == "c.wwwweb.top" &&
                endpoint.port in setOf(-1, 443) && endpoint.rawUserInfo == null) { "Apple Music 密钥接口无效" }
            for (segment in playlist.segments) {
                coroutineContext.ensureActive()
                if (templates.containsKey(segment.keyUri)) continue
                require(segment.keyUri.startsWith("skd://")) { "Apple Music 分片缺少密钥标识" }
                val musicId = if (segment.keyUri == "skd://itunes.apple.com/P000000000/s1/e1") "0" else adamId
                val body = JSONObject().put("source", "am").put("musicId", musicId)
                    .put("uri", segment.keyUri).toString().toRequestBody("application/json".toMediaType())
                val request = Request.Builder().url(endpoint.toString()).header("X-Api-Key", card).post(body).build()
                val json = JSONObject(appleCredentialHttpClient.newCall(request).awaitBody())
                when (json.optInt("code")) {
                    200 -> Unit
                    401, 403 -> throw AppleServiceException("ikun 卡密无效或已过期，请在设置中重新导入")
                    else -> throw AppleServiceException("Apple Music 解密模板获取失败")
                }
                val data = json.optJSONObject("data") ?: throw AppleServiceException("Apple Music 解密模板无效")
                templates[segment.keyUri] = TemariTemplate(data.toString())
            }
            val index = AppleTrackIndexer(AppleSegmentIndexer(ranges)).readTrackIndex(
                playlist.fileUrl, playlist.segments, init.trex, init.ivSize,
            )
            coroutineContext.ensureActive()
            return PreparedAppleTrack(playlist, init, buildAppleTrackHeader(init, index), templates)
        } catch (error: Throwable) {
            templates.values.forEach { runCatching { it.close() } }
            throw error
        }
    }

    private companion object { const val ORIGIN = "https://c.wwwweb.top" }
}
