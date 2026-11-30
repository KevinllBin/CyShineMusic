package com.cyshine.apple_music_stream

import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Response
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

internal val appleCredentialHttpClient by lazy {
    sharedAppleHttpClient.newBuilder().followRedirects(false).followSslRedirects(false).build()
}

internal suspend fun Call.awaitBody(service: ApplePlaybackService? = null): String = suspendCancellableCoroutine { continuation ->
    continuation.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) {
            if (continuation.isActive) continuation.resumeWithException(IOException("Apple Music 网络请求失败", e))
        }

        override fun onResponse(call: Call, response: Response) {
            val result = runCatching {
                response.use {
                    if (service != null && it.code in setOf(401, 403)) {
                        throw AppleServiceException("${service.label} 卡密无效或已过期，请在设置中重新导入", it.code)
                    }
                    if (!it.isSuccessful) throw AppleServiceException("Apple Music 服务请求失败（HTTP ${it.code}）", it.code)
                    val body = it.body ?: throw IOException("Apple Music 响应为空")
                    require(body.contentLength() <= 16L * 1024 * 1024) { "Apple Music 响应过大" }
                    body.string()
                }
            }
            if (continuation.isActive) result.onSuccess { continuation.resume(it) }
                .onFailure { continuation.resumeWithException(it) }
        }
    })
}
