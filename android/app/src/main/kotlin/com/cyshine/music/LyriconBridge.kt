package com.cyshine.music

import android.content.Context
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.proify.lyricon.lyric.model.LyricWord
import io.github.proify.lyricon.lyric.model.RichLyricLine
import io.github.proify.lyricon.lyric.model.Song
import io.github.proify.lyricon.provider.ConnectionListener
import io.github.proify.lyricon.provider.LyriconFactory
import io.github.proify.lyricon.provider.LyriconProvider
import io.github.proify.lyricon.provider.ProviderLogo
import io.github.proify.lyricon.provider.ProviderMetadata
import java.util.concurrent.Executors

/**
 * Bridges the Flutter player state into Lyricon (词幕).
 *
 * The provider library talks to Lyricon's center service (injected into
 * System UI by the LSPosed module). All provider calls are serialized on a
 * single worker thread so song/lyric payloads keep their order and large
 * lyric lists never block the platform thread.
 */
class LyriconBridge(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "cy_shine_music/lyricon"
        private const val TAG = "LyriconBridge"
    }

    private val worker = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "lyricon-bridge").apply { isDaemon = true }
    }

    @Volatile
    private var provider: LyriconProvider? = null

    @Volatile
    private var connected = false

    @Volatile
    private var lastSong: Song? = null

    @Volatile
    private var lastPositionMs: Long = 0L

    @Volatile
    private var lastPlaying: Boolean? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> {
                worker.execute { runCatching { ensureProvider() }.onFailure { log(it) } }
                result.success(true)
            }
            "setSong" -> {
                val payload = call.arguments as? Map<*, *>
                worker.execute {
                    runCatching { applySong(payload) }.onFailure { log(it) }
                }
                result.success(true)
            }
            "setPosition" -> {
                val position = (call.arguments as? Number)?.toLong() ?: 0L
                lastPositionMs = position
                worker.execute {
                    runCatching {
                        provider?.player?.setPosition(position)
                    }.onFailure { log(it) }
                }
                result.success(true)
            }
            "seekTo" -> {
                val position = (call.arguments as? Number)?.toLong() ?: 0L
                lastPositionMs = position
                worker.execute {
                    runCatching {
                        provider?.player?.seekTo(position)
                    }.onFailure { log(it) }
                }
                result.success(true)
            }
            "setPlaybackState" -> {
                val playing = call.arguments as? Boolean ?: false
                lastPlaying = playing
                worker.execute {
                    runCatching {
                        provider?.player?.setPlaybackState(playing)
                    }.onFailure { log(it) }
                }
                result.success(true)
            }
            "clear" -> {
                lastSong = null
                lastPlaying = null
                lastPositionMs = 0L
                worker.execute {
                    runCatching {
                        provider?.player?.setSong(null)
                    }.onFailure { log(it) }
                }
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    /** Releases the provider when the Flutter engine goes away. */
    fun dispose() {
        runCatching {
            provider?.unregister()
            provider?.destroy()
        }
        provider = null
        worker.shutdown()
    }

    private fun ensureProvider(): LyriconProvider {
        provider?.let { return it }
        val app = context.applicationContext
        val created = LyriconFactory.createProvider(
            context = app,
            providerPackageName = app.packageName,
            playerPackageName = app.packageName,
            logo = providerLogo(app),
            metadata = ProviderMetadata(
                mapOf(
                    "name" to appName(app),
                    "author" to "Ckey",
                    "description" to "词音内置歌词提供端",
                ),
            ),
        )
        created.autoSync = true
        created.service.addConnectionListener(object : ConnectionListener {
            override fun onConnected(provider: LyriconProvider) {
                connected = true
                replay()
            }

            override fun onReconnected(provider: LyriconProvider) {
                connected = true
                replay()
            }

            override fun onDisconnected(provider: LyriconProvider) {
                connected = false
            }

            override fun onConnectTimeout(provider: LyriconProvider) {
                connected = false
            }
        })
        created.register()
        provider = created
        return created
    }

    /** Pushes the latest cached state after Lyricon (re)connects. */
    private fun replay() {
        worker.execute {
            runCatching {
                val player = provider?.player ?: return@runCatching
                lastSong?.let {
                    player.setSong(it)
                    player.setDisplayTranslation(true)
                    player.setDisplayRoma(true)
                }
                player.setPosition(lastPositionMs)
                lastPlaying?.let { player.setPlaybackState(it) }
            }.onFailure { log(it) }
        }
    }

    private fun applySong(payload: Map<*, *>?) {
        val player = provider?.player ?: return
        if (payload == null) {
            lastSong = null
            player.setSong(null)
            return
        }
        val song = songFrom(payload)
        lastSong = song
        player.setSong(song)
        player.setDisplayTranslation(true)
        player.setDisplayRoma(true)
    }

    private fun songFrom(payload: Map<*, *>): Song {
        val lyrics = (payload["lyrics"] as? List<*>)
            ?.mapNotNull { it as? Map<*, *> }
            ?.map { lineFrom(it) }
        return Song(
            id = payload["id"] as? String,
            name = payload["name"] as? String,
            artist = payload["artist"] as? String,
            duration = (payload["duration"] as? Number)?.toLong() ?: 0L,
            lyrics = lyrics,
        )
    }

    private fun lineFrom(line: Map<*, *>): RichLyricLine {
        val words = (line["words"] as? List<*>)
            ?.mapNotNull { it as? Map<*, *> }
            ?.map { wordFrom(it) }
        return RichLyricLine(
            begin = (line["begin"] as? Number)?.toLong() ?: 0L,
            end = (line["end"] as? Number)?.toLong() ?: 0L,
            text = line["text"] as? String,
            words = words,
            translation = line["translation"] as? String,
            roma = line["roma"] as? String,
        )
    }

    private fun wordFrom(word: Map<*, *>): LyricWord = LyricWord(
        begin = (word["begin"] as? Number)?.toLong() ?: 0L,
        end = (word["end"] as? Number)?.toLong() ?: 0L,
        text = word["text"] as? String,
    )

    private fun appName(context: Context): String = runCatching {
        val info = context.packageManager.getApplicationInfo(context.packageName, 0)
        context.packageManager.getApplicationLabel(info).toString()
    }.getOrDefault("词音")

    /**
     * Lyricon shows this logo in its module list and status bar. The mark is a
     * transparent, monochrome SVG simplified from the app icon (three slanted
     * strokes plus a sparkle); `colorful` stays false so Lyricon tints it with
     * the lyric-derived colors.
     */
    private fun providerLogo(context: Context): ProviderLogo? = runCatching {
        val svg = context.resources.openRawResource(R.raw.lyricon_logo)
            .bufferedReader()
            .use { it.readText() }
        ProviderLogo.fromSvg(svg)
    }.getOrNull()

    private fun log(error: Throwable) {
        Log.w(TAG, "lyricon bridge failure: ${error.message}", error)
    }
}
