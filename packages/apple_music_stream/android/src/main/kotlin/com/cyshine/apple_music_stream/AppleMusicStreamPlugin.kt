package com.cyshine.apple_music_stream

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.cancel
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import java.util.concurrent.ConcurrentHashMap

class AppleMusicStreamPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private var scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val server = AppleStreamServer()
    private val lock = Any()
    private val jobs = mutableMapOf<String, Job>()
    @Volatile private var attached = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = true
        channel = MethodChannel(binding.binaryMessenger, "cy_shine_music/apple_music_stream")
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id").orEmpty()
        if (!Regex("[a-zA-Z0-9-]{24,80}").matches(id)) {
            result.error("APPLE_ARGUMENTS", "Apple Music 会话无效", null)
            return
        }
        when (call.method) {
            "release" -> {
                release(id)
                result.success(null)
            }
            "prepare" -> {
                val url = call.argument<String>("url").orEmpty()
                val adamId = call.argument<String>("adamId").orEmpty()
                val endpoint = call.argument<String>("keyEndpoint").orEmpty()
                val card = call.argument<String>("card").orEmpty()
                val service = ApplePlaybackService.fromWireName(call.argument<String>("service"))
                val codec = call.argument<String>("codec")
                if (service == null || !url.startsWith("https://") || card.isEmpty() || !Regex("\\d+").matches(adamId)) {
                    result.error("APPLE_ARGUMENTS", "Apple Music 播放信息无效", null)
                    return
                }
                synchronized(lock) {
                    if (jobs.containsKey(id) || server.tracks.containsKey(id)) {
                        result.error("APPLE_ARGUMENTS", "Apple Music 会话已存在", null)
                        return
                    }
                    val job = scope.launch {
                        var prepared: PreparedAppleTrack? = null
                        var replied = false
                        val timings = ConcurrentHashMap<String, Any>()
                        try {
                            withTimeout(90_000) {
                                prepared = AppleTrackPreparer(timings = timings).prepare(url, adamId, endpoint, card, service, codec)
                            }
                            val reader = AppleVirtualTrackReader(checkNotNull(prepared))
                            val address = synchronized(lock) {
                                coroutineContext.ensureActive()
                                if (!server.isAlive) server.start(NanoTimeout, true)
                                server.tracks[id] = reader
                                prepared = null // The reader now owns its templates.
                                "http://127.0.0.1:${server.listeningPort}/$id.m4a"
                            }
                            withContext(Dispatchers.Main) {
                                result.success(mapOf("url" to address, "timings" to timings.toMap()))
                                replied = true
                            }
                        } catch (error: Throwable) {
                            withContext(NonCancellable) {
                                server.tracks.remove(id)?.let { runCatching { it.close() } }
                                prepared?.let { runCatching { it.close() } }
                            }
                            val message = when (error) {
                                is TimeoutCancellationException -> "Apple Music 音频准备超时，请重试"
                                is CancellationException -> "Apple Music 请求已取消"
                                is AppleServiceException -> error.message
                                else -> "Apple Music 音频准备失败，请检查网络或更换音质"
                            }
                            // A cancelled MethodChannel call must still receive a reply;
                            // otherwise every rapid track switch retains a pending Dart future.
                            withContext(NonCancellable + Dispatchers.Main) {
                                if (attached && !replied) result.error("APPLE_STREAM", message, timings.toMap())
                            }
                        } finally {
                            synchronized(lock) { jobs.remove(id) }
                        }
                    }
                    jobs[id] = job
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun release(id: String) {
        val reader = synchronized(lock) {
            jobs.remove(id)?.cancel()
            server.tracks.remove(id)
        }
        if (reader != null) scope.launch { runCatching { reader.close() } }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        channel.setMethodCallHandler(null)
        synchronized(lock) {
            jobs.values.forEach { it.cancel() }
            jobs.clear()
        }
        server.stop()
        // Cleanup survives cancellation of pending preparations.
        val tracks = server.tracks.values.toList()
        server.tracks.clear()
        scope.launch { tracks.forEach { runCatching { it.close() } }; scope.cancel() }
    }

    private companion object { const val NanoTimeout = 60_000 }
}
