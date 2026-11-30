package com.cyshine.apple_music_stream

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.io.IOException
import java.net.URI
import java.util.concurrent.ConcurrentHashMap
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

class AppleServiceException(message: String, val httpStatus: Int? = null) : IOException(message)

enum class ApplePlaybackService(val wireName: String, private val host: String, val label: String) {
    IKUN("ikun", "c.wwwweb.top", "ikun"),
    CERU("ceru", "source.shiqianjiang.cn", "聆澜");

    internal fun endpoint(value: String): URI {
        val endpoint = URI("https://$host").resolve(value)
        require(endpoint.scheme == "https" && endpoint.host == host &&
            endpoint.port in setOf(-1, 443) && endpoint.rawUserInfo == null) { "Apple Music 模板接口无效" }
        return endpoint
    }

    internal fun templateData(envelope: JSONObject): JSONObject {
        if (this == IKUN || envelope.has("code")) {
            when (val code = envelope.optInt("code")) {
                200 -> Unit
                401, 403 -> throw AppleServiceException("$label 卡密无效或已过期，请在设置中重新导入", code)
                else -> throw AppleServiceException("Apple Music 解密模板获取失败", code)
            }
        }
        return envelope.optJSONObject("data") ?: if (this == CERU) {
            envelope
        } else {
            throw AppleServiceException("Apple Music 解密模板无效")
        }
    }

    companion object {
        internal fun fromWireName(name: String?): ApplePlaybackService? =
            if (name == null) IKUN else entries.firstOrNull { it.wireName == name }
    }
}

class AppleTrackPreparer(
    private val ranges: AppleRangeClient = AppleRangeClient(),
    private val timings: ConcurrentHashMap<String, Any>? = null,
) {
    suspend fun prepare(
        url: String,
        adamId: String,
        keyEndpoint: String,
        card: String,
        service: ApplePlaybackService = ApplePlaybackService.IKUN,
        codec: String? = null,
    ): PreparedAppleTrack {
        val endpoint = service.endpoint(keyEndpoint)
        val playlist = timed("playlist") {
            val text = sharedAppleHttpClient.newCall(Request.Builder().url(url).build()).awaitBody()
            val variant = selectAppleVariantUrl(url, text, codec)
            if (variant == null) {
                parseApplePlaylist(url, text)
            } else {
                val media = sharedAppleHttpClient.newCall(Request.Builder().url(variant).build()).awaitBody()
                parseApplePlaylist(variant, media)
            }
        }
        require(playlist.segments.size <= 2000) { "Apple Music 分片数量过多" }
        val initialization = playlist.initialization
        require(!initialization.isEmpty() && initialization.last - initialization.first < 16L * 1024 * 1024) {
            "Apple Music 初始化段无效"
        }
        val templates = linkedMapOf<String, AppleSampleDecryptor>()
        try {
            val (init, header) = coroutineScope {
                val indexedTrack = async {
                    val init = timed("init") {
                        parseAppleInitSegment(ranges.fetch(playlist.fileUrl, initialization.first, initialization.last))
                    }
                    val header = timed("index") {
                        val index = AppleTrackIndexer(AppleSegmentIndexer(ranges)).readTrackIndex(
                            playlist.fileUrl, playlist.segments, init.trex, init.ivSize,
                        )
                        buildAppleTrackHeader(init, index)
                    }
                    init to header
                }
                timed("template") {
                    loadTemplates(playlist, endpoint, adamId, card, service, templates)
                }
                indexedTrack.await()
            }
            coroutineContext.ensureActive()
            return PreparedAppleTrack(playlist, init, header, templates)
        } catch (error: Throwable) {
            templates.values.forEach { runCatching { it.close() } }
            throw error
        }
    }

    private suspend fun loadTemplates(
        playlist: ApplePlaylist,
        endpoint: URI,
        adamId: String,
        card: String,
        service: ApplePlaybackService,
        templates: MutableMap<String, AppleSampleDecryptor>,
    ) {
        for (segment in playlist.segments) {
            coroutineContext.ensureActive()
            if (templates.containsKey(segment.keyUri)) continue
            require(segment.keyUri.startsWith("skd://")) { "Apple Music 分片缺少密钥标识" }
            val musicId = if (segment.keyUri == "skd://itunes.apple.com/P000000000/s1/e1") "0" else adamId
            val body = JSONObject().put("source", "am").put("musicId", musicId)
                .put("uri", segment.keyUri).toString().toRequestBody("application/json".toMediaType())
            val request = Request.Builder().url(endpoint.toString()).header("X-Api-Key", card).post(body).build()
            val json = JSONObject(appleCredentialHttpClient.newCall(request).awaitBody(service))
            templates[segment.keyUri] = TemariTemplate(service.templateData(json).toString())
        }
    }

    private suspend fun <T> timed(stage: String, run: suspend () -> T): T {
        val start = System.nanoTime()
        try {
            return run()
        } catch (error: Throwable) {
            if (error !is CancellationException || error is TimeoutCancellationException) {
                timings?.put("${stage}Error", (error.cause ?: error).javaClass.simpleName)
                if (error is AppleServiceException) {
                    error.httpStatus?.let { timings?.put("${stage}Status", it) }
                }
            }
            throw error
        } finally {
            timings?.put("${stage}Ms", (System.nanoTime() - start) / 1_000_000)
        }
    }
}
