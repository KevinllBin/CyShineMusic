// Adapted from ikunshare/kunyin (MIT); see packages/apple_music_stream/LICENSE.kunyin.
package com.cyshine.apple_music_stream

import java.net.URI

data class AppleSegment(
    val uri: String,
    val start: Long,
    val end: Long,
    val keyUri: String
)

data class ApplePlaylist(
    val fileUrl: String,
    val segments: List<AppleSegment>,
    val initialization: LongRange = 0L until segments.first().start
)

private val KEY_URI = Regex("URI=\"([^\"]+)\"")
private val KEY_FORMAT = Regex("KEYFORMAT=\"com\\.apple\\.streamingkeydelivery\"")

private val CODECS = Regex("CODECS=\"([^\"]+)\"")
private val MAP_RANGE = Regex("BYTERANGE=\"([^\"]+)\"")

internal fun selectAppleVariantUrl(playlistUrl: String, text: String, codec: String?): String? {
    val lines = text.lineSequence().map(String::trim).toList()
    val variants = lines.mapIndexedNotNull { index, line ->
        if (!line.startsWith("#EXT-X-STREAM-INF:")) return@mapIndexedNotNull null
        val uri = lines.getOrNull(index + 1)
        if (uri.isNullOrEmpty() || uri.startsWith('#')) return@mapIndexedNotNull null
        val codecs = CODECS.find(line)?.groupValues?.get(1).orEmpty().split(',').map(String::trim)
        uri to codecs.any { it.equals("alac", ignoreCase = true) }
    }
    if (variants.isEmpty()) return null
    val wantsAlac = codec?.contains("alac", ignoreCase = true)
    val preferred = variants.firstOrNull { wantsAlac != null && it.second == wantsAlac } ?: variants.first()
    val uri = URI(playlistUrl).resolve(preferred.first)
    require(uri.scheme == "https" && uri.host != null && uri.rawUserInfo == null) { "Apple Music HLS 音轨地址无效" }
    return uri.toString()
}

fun parseApplePlaylist(playlistUrl: String, text: String): ApplePlaylist {
    val segments = mutableListOf<AppleSegment>()
    var keyUri = ""
    var pendingLength: Long? = null
    var pendingOffset: Long? = null
    var pending = false
    var nextOffset = 0L
    var initialization: LongRange? = null
    var initializationUrl: String? = null

    text.lines().forEach { rawLine ->
        val line = rawLine.trim()
        when {
            line.startsWith("#EXT-X-MAP:") -> {
                val uri = KEY_URI.find(line)?.groupValues?.get(1)
                val bytes = MAP_RANGE.find(line)?.groupValues?.get(1)
                if (uri != null && bytes != null) {
                    val parts = bytes.split('@', limit = 2)
                    val length = parts[0].toLongOrNull()
                    val start = parts.getOrNull(1)?.let { it.toLongOrNull() ?: -1L } ?: 0L
                    require(length != null && length > 0 && start >= 0) { "HLS 初始化段字节范围无效" }
                    val endExclusive = Math.addExact(start, length)
                    val range = start until endExclusive
                    val url = URI(playlistUrl).resolve(uri).toString()
                    require(initialization == null || (initialization == range && initializationUrl == url)) {
                        "HLS 中途更换初始化段"
                    }
                    initialization = range
                    initializationUrl = url
                    if (segments.isEmpty()) nextOffset = endExclusive
                }
            }
            line.startsWith("#EXT-X-KEY:") -> {
                val uri = KEY_URI.find(line)?.groupValues?.get(1)
                if (uri != null && (KEY_FORMAT.containsMatchIn(line) || uri.startsWith("skd://"))) {
                    keyUri = uri
                }
            }
            line.startsWith("#EXT-X-BYTERANGE:") -> {
                val value = line.removePrefix("#EXT-X-BYTERANGE:")
                val parts = value.split('@', limit = 2)
                pendingLength = parts[0].toLongOrNull()
                pendingOffset = parts.getOrNull(1)?.let { it.toLongOrNull() ?: -1L }
                pending = true
            }
            line.isNotEmpty() && !line.startsWith('#') && pending -> {
                val length = pendingLength
                val start = pendingOffset ?: nextOffset
                if (length == null || length <= 0L || start < 0L) {
                    throw IllegalArgumentException("HLS 分片字节范围无效")
                }
                val end = try {
                    Math.addExact(start, length - 1L)
                } catch (_: ArithmeticException) {
                    throw IllegalArgumentException("HLS 分片字节范围无效")
                }
                val uri = URI(playlistUrl).resolve(line).toString()
                segments += AppleSegment(uri, start, end, keyUri)
                nextOffset = try {
                    Math.addExact(end, 1L)
                } catch (_: ArithmeticException) {
                    throw IllegalArgumentException("HLS 分片字节范围无效")
                }
                pending = false
                pendingLength = null
                pendingOffset = null
            }
        }
    }

    if (segments.isEmpty()) throw IllegalArgumentException("HLS 没有可用的字节分片")
    val fileUrl = segments.first().uri
    if (segments.any { it.uri != fileUrl }) {
        throw IllegalArgumentException("暂不支持多个独立音频文件组成的 HLS")
    }
    require(initializationUrl == null || initializationUrl == fileUrl) {
        "HLS 初始化段与音频分片位于不同文件"
    }
    return ApplePlaylist(fileUrl, segments, initialization ?: (0L until segments.first().start))
}
