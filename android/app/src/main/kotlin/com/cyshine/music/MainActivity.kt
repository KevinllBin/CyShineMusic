package com.cyshine.music

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Intent
import android.graphics.Color
import android.hardware.display.DisplayManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import android.provider.OpenableColumns
import android.view.Display
import android.view.Surface
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.webkit.MimeTypeMap
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.lang.reflect.Array
import java.util.Locale
import java.util.UUID
import kotlin.math.abs
import org.jaudiotagger.audio.AudioFileIO
import org.jaudiotagger.tag.FieldKey
import org.jaudiotagger.tag.Tag
import org.jaudiotagger.tag.images.AndroidArtwork
import org.jaudiotagger.tag.reference.PictureTypes

class MainActivity : AudioServiceActivity() {
    private val mediaScanChannel = "cy_shine_music/media_scan"
    private val audioIntentChannel = "cy_shine_music/audio_intent"
    private val nativeTaggerChannel = "cy_shine_music/native_tagger"
    private val appTaskChannel = "cy_shine_music/app_task"
    private val storageBrowserChannel = "cy_shine_music/storage_browser"
    private var incomingAudioChannel: MethodChannel? = null
    private var pendingAudioUri: Uri? = null
    private var displayListener: DisplayManager.DisplayListener? = null
    private var screenCorners: ScreenCornersBridge? = null
    private var lyriconBridge: LyriconBridge? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState?.containsKey("pendingExternalAudio") == true) {
            pendingAudioUri = savedInstanceState.getString("pendingExternalAudio")?.let(Uri::parse)
            if (pendingAudioUri != null) incomingAudioChannel?.invokeMethod("audioAvailable", null)
        } else {
            handleIncomingAudioIntent(intent)
        }
        applyEdgeToEdgeSystemBars()
        applyHighestRefreshRate()
        registerDisplayListener()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingAudioIntent(intent)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("pendingExternalAudio", pendingAudioUri?.toString())
        super.onSaveInstanceState(outState)
    }

    override fun onResume() {
        super.onResume()
        applyEdgeToEdgeSystemBars()
        applyHighestRefreshRate()
        window.decorView.post { screenCorners?.refresh() }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyEdgeToEdgeSystemBars()
            applyHighestRefreshRate()
        }
    }

    override fun onDestroy() {
        lyriconBridge?.dispose()
        lyriconBridge = null
        screenCorners?.dispose()
        screenCorners = null
        unregisterDisplayListener()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        screenCorners = ScreenCornersBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        LyriconBridge(applicationContext).also { bridge ->
            lyriconBridge = bridge
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LyriconBridge.CHANNEL)
                .setMethodCallHandler(bridge)
        }
        if (!flutterEngine.plugins.has(ArtworkColorsPlugin::class.java)) {
            flutterEngine.plugins.add(ArtworkColorsPlugin())
        }
        if (!flutterEngine.plugins.has(SafStoragePlugin::class.java)) {
            flutterEngine.plugins.add(SafStoragePlugin())
        }
        if (!flutterEngine.plugins.has(MediaLibraryPlugin::class.java)) {
            flutterEngine.plugins.add(MediaLibraryPlugin())
        }
        val appIcons = AppIconManager(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cy_shine_music/app_icon")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "getCurrentIcon" -> result.success(appIcons.currentIcon())
                        "setIcon" -> {
                            val code = call.argument<String>("icon")
                            if (code == null) {
                                result.error("INVALID_ARGS", "请选择应用图标", null)
                            } else {
                                result.success(appIcons.setIcon(code))
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("ICON_CHANGE_FAILED", "无法更换桌面图标", error.toString())
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mediaScanChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scan" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("INVALID_ARGS", "path is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            MediaScannerConnection.scanFile(
                                applicationContext,
                                arrayOf(path),
                                null,
                                null,
                            )
                            // Best-effort: also broadcast for legacy media stores.
                            sendBroadcast(
                                Intent(Intent.ACTION_MEDIA_SCANNER_SCAN_FILE).apply {
                                    data = Uri.fromFile(java.io.File(path))
                                },
                            )
                            result.success(true)
                        } catch (e: Throwable) {
                            result.error("SCAN_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, storageBrowserChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "listRoots" -> {
                        try {
                            result.success(
                                listStorageRoots().map {
                                    storageEntry(
                                        file = it.file,
                                        isRoot = true,
                                        label = it.label,
                                        removable = it.removable,
                                        state = it.state,
                                    )
                                },
                            )
                        } catch (e: Throwable) {
                            result.error("LIST_ROOTS_FAILED", e.message, e.toString())
                        }
                    }
                    "listChildren" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("INVALID_ARGS", "path is required", null)
                            return@setMethodCallHandler
                        }
                        val includeFiles = call.argument<Boolean>("includeFiles") == true
                        Thread {
                            try {
                                val entries = listDirectoryChildren(path, includeFiles).map {
                                    storageEntry(file = it, isRoot = false)
                                }
                                runOnUiThread { result.success(entries) }
                            } catch (e: Throwable) {
                                runOnUiThread {
                                    result.error("LIST_CHILDREN_FAILED", e.message, e.toString())
                                }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, audioIntentChannel)
            .also { incomingAudioChannel = it }
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "takePendingAudio" -> {
                        val uri = pendingAudioUri
                        pendingAudioUri = null
                        if (uri == null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            try {
                                result.success(resolveIncomingAudio(uri))
                            } catch (e: Exception) {
                                result.error("READ_AUDIO_FAILED", "无法读取外部音乐文件", e.toString())
                            }
                        }.start()
                    }
                    "openAudio" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("INVALID_ARGS", "path is required", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val uri = if (path.startsWith("content://")) {
                                Uri.parse(path)
                            } else {
                                val file = File(path)
                                check(file.exists()) { "file does not exist" }
                                FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                            }
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "audio/*")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(Intent.createChooser(intent, "播放音乐"))
                            result.success(true)
                        } catch (e: Throwable) {
                            result.error("OPEN_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, nativeTaggerChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "read" -> readAudioTags(call.arguments as? Map<*, *>, result)
                    "write" -> writeAudioTags(call.arguments as? Map<*, *>, result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, appTaskChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "moveToBack" -> result.success(moveTaskToBack(true))
                    "exportLog" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "缺少日志快照", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            try {
                                val exported = AppLogExport.save(applicationContext, path)
                                runOnUiThread { result.success(exported) }
                            } catch (failure: Throwable) {
                                runOnUiThread { result.error("LOG_EXPORT_FAILED", "无法导出日志", failure.message) }
                            }
                        }.start()
                    }
                    "diagnostics" -> {
                        val power = getSystemService(POWER_SERVICE) as PowerManager
                        result.success(mapOf(
                            "manufacturer" to Build.MANUFACTURER,
                            "model" to Build.MODEL,
                            "androidRelease" to Build.VERSION.RELEASE,
                            "sdk" to Build.VERSION.SDK_INT,
                            "abis" to Build.SUPPORTED_ABIS.toList(),
                            "powerSaveMode" to power.isPowerSaveMode,
                            "batteryOptimizationIgnored" to (
                                Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                                    power.isIgnoringBatteryOptimizations(packageName)
                            ),
                            "deviceIdleMode" to (
                                Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && power.isDeviceIdleMode
                            ),
                            "notificationsEnabled" to NotificationManagerCompat.from(this).areNotificationsEnabled(),
                            "recentProcessExits" to recentProcessExits(),
                            "processExitHistorySupported" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R),
                            "javaCrash" to AndroidCrashHandler.read(applicationContext),
                            "memory" to memoryDiagnostics(),
                        ))
                    }
                    "clearCrashLog" -> {
                        AndroidCrashHandler.clear(applicationContext)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Android keeps a short history of why an application's process exited.
     * Reading it on the next launch lets the Dart logger distinguish a crash
     * or ANR from a normal task stop, even when no Dart callback ran.
     */
    private fun recentProcessExits(): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        val manager = getSystemService(ACTIVITY_SERVICE) as? ActivityManager
            ?: return emptyList()
        return runCatching {
            manager.getHistoricalProcessExitReasons(packageName, 0, 5).map { info ->
                mapOf(
                    "reason" to info.reason,
                    "reasonName" to processExitReasonName(info.reason),
                    "status" to info.status,
                    "timestamp" to info.timestamp,
                    "importance" to info.importance,
                    "pid" to info.pid,
                    "processName" to info.processName,
                    "pssKb" to info.pss,
                    "rssKb" to info.rss,
                    "description" to info.description,
                    "nativeTrace" to nativeTrace(info),
                )
            }
        }.getOrDefault(emptyList())
    }

    // Diagnostics run on every lifecycle change; parse each tombstone once.
    private val nativeTraces = HashMap<Long, String?>()

    /** The crashing thread's backtrace from the tombstone of a native crash. */
    private fun nativeTrace(info: ApplicationExitInfo): String? {
        if (info.reason != ApplicationExitInfo.REASON_CRASH_NATIVE) return null
        return nativeTraces.getOrPut(info.timestamp) {
            runCatching { info.traceInputStream?.let(TombstoneSummary::read) }
                .getOrElse { "tombstone unavailable: ${it.javaClass.simpleName}" }
        }
    }

    private fun memoryDiagnostics(): Map<String, Any> {
        val memory = ActivityManager.MemoryInfo()
        val manager = getSystemService(ACTIVITY_SERVICE) as ActivityManager
        manager.getMemoryInfo(memory)
        val runtime = Runtime.getRuntime()
        return mapOf(
            "availableBytes" to memory.availMem,
            "totalBytes" to memory.totalMem,
            "lowMemory" to memory.lowMemory,
            "javaHeapUsedBytes" to (runtime.totalMemory() - runtime.freeMemory()),
            "javaHeapMaxBytes" to runtime.maxMemory(),
            "nativeHeapAllocatedBytes" to Debug.getNativeHeapAllocatedSize(),
        )
    }

    private fun processExitReasonName(reason: Int): String = when (reason) {
        0 -> "UNKNOWN"
        1 -> "EXIT_SELF"
        2 -> "SIGNALED"
        3 -> "LOW_MEMORY"
        4 -> "CRASH"
        5 -> "CRASH_NATIVE"
        6 -> "ANR"
        7 -> "INITIALIZATION_FAILURE"
        8 -> "PERMISSION_CHANGE"
        9 -> "EXCESSIVE_RESOURCE_USAGE"
        10 -> "USER_REQUESTED"
        11 -> "USER_STOPPED"
        12 -> "DEPENDENCY_DIED"
        13 -> "OTHER"
        14 -> "FREEZER"
        15 -> "PACKAGE_STATE_CHANGE"
        16 -> "PACKAGE_UPDATED"
        17 -> "MEMORY_LIMITER"
        18 -> "ANOMALY"
        else -> "UNKNOWN_$reason"
    }

    private fun handleIncomingAudioIntent(intent: Intent) {
        if (intent.action != Intent.ACTION_VIEW) return
        val uri = intent.data ?: return
        if (uri.scheme != "content" && uri.scheme != "file") return
        pendingAudioUri = uri
        incomingAudioChannel?.invokeMethod("audioAvailable", null)
    }

    private fun resolveIncomingAudio(uri: Uri): String {
        if (uri.scheme == "file") {
            val file = File(requireNotNull(uri.path))
            require(file.isFile && file.canRead()) { "文件不存在或没有读取权限" }
            return file.absolutePath
        }

        // Providers grant URI access, not access to a physical path. Copy while
        // the grant is valid so the existing file player and tag reader can use it.
        val displayName = runCatching {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        }.getOrNull() ?: uri.lastPathSegment ?: "外部音乐"
        var safeName = displayName.substringAfterLast('/').substringAfterLast('\\')
            .replace(Regex("[\\x00-\\x1f]"), "_")
        if (safeName.isBlank() || safeName == "." || safeName == "..") safeName = "外部音乐"
        val namedExtension = safeName.substringAfterLast('.', "")
            .takeIf { it.length in 1..10 && it.all(Char::isLetterOrDigit) }
        val extension = namedExtension ?: run {
            val mimeType = contentResolver.getType(uri)?.substringBefore(';')
            MimeTypeMap.getSingleton().getExtensionFromMimeType(mimeType)
        }
        // Bound UTF-8 filename length and preserve the extension used by BASS.
        val baseName = if (namedExtension == null) safeName else safeName.substringBeforeLast('.')
        safeName = baseName.take(60) + if (extension.isNullOrBlank()) "" else ".$extension"

        val root = File(cacheDir, "external_audio")
        val directory = File(root, UUID.randomUUID().toString())
        check(directory.mkdirs()) { "无法创建音乐缓存" }
        val file = File(directory, safeName)
        try {
            val input = contentResolver.openInputStream(uri) ?: error("无法打开音乐文件")
            input.use { source -> file.outputStream().use { target -> source.copyTo(target) } }
            require(file.length() > 0) { "音乐文件为空" }
        } catch (e: Exception) {
            directory.deleteRecursively()
            throw e
        }

        // Keep recent files for session restoration without accumulating every
        // file ever opened. Never overwrite the file the player is still using.
        root.listFiles()?.filter { it.isDirectory && it != directory }
            ?.sortedByDescending { it.lastModified() }?.drop(4)
            ?.forEach { it.deleteRecursively() }
        return file.absolutePath
    }

    private fun readAudioTags(arguments: Map<*, *>?, result: MethodChannel.Result) {
        val path = arguments?.get("path") as? String
        val includeLyrics = arguments?.get("includeLyrics") as? Boolean ?: true
        val includeArtwork = arguments?.get("includeArtwork") as? Boolean ?: true
        if (path.isNullOrEmpty()) {
            result.error("INVALID_ARGS", "path is required", null)
            return
        }

        Thread {
            try {
                val payload = ContentAudioTags.read(applicationContext, path, includeLyrics, includeArtwork)
                // MethodChannel.Result is thread-safe. Reply here so encoding a
                // large artwork ByteArray never runs on Android's main thread.
                result.success(payload)
            } catch (e: Throwable) {
                result.error("NATIVE_TAGGER_READ_FAILED", e.message, e.toString())
            }
        }.start()
    }

    private fun writeAudioTags(arguments: Map<*, *>?, result: MethodChannel.Result) {
        val path = arguments?.get("path") as? String
        if (path.isNullOrEmpty()) {
            result.error("INVALID_ARGS", "path is required", null)
            return
        }

        Thread {
            try {
                val file = java.io.File(path)
                if (!file.exists()) {
                    runOnUiThread {
                        result.error("NOT_FOUND", "file does not exist", null)
                    }
                    return@Thread
                }

                val audioFile = AudioFileIO.read(file)
                val tag = audioFile.tagOrCreateDefault
                setTextField(tag, FieldKey.TITLE, arguments["title"] as? String)
                setTextField(tag, FieldKey.ARTIST, arguments["artist"] as? String)
                setTextField(tag, FieldKey.ALBUM, arguments["album"] as? String)
                setTextField(tag, FieldKey.LYRICS, arguments["lyrics"] as? String)

                val artwork = arguments["artwork"] as? ByteArray
                if (artwork != null && artwork.isNotEmpty()) {
                    val artworkMimeType =
                        (arguments["artworkMimeType"] as? String)
                            ?.takeIf { it.startsWith("image/") }
                            ?: "image/jpeg"
                    val image = AndroidArtwork().apply {
                        binaryData = artwork
                        mimeType = artworkMimeType
                        pictureType = PictureTypes.DEFAULT_ID
                    }
                    runCatching { tag.deleteArtworkField() }
                    tag.setField(image)
                }

                audioFile.tag = tag
                AudioFileIO.write(audioFile)

                val written = AudioFileIO.read(file).tagOrCreateDefault
                val lyricsLength = written.getFirst(FieldKey.LYRICS).length
                val artworkLength = runCatching {
                    written.firstArtwork?.binaryData?.size ?: 0
                }.getOrDefault(0)

                runOnUiThread {
                    result.success(
                        mapOf(
                            "lyricsLength" to lyricsLength,
                            "artworkLength" to artworkLength,
                        ),
                    )
                }
            } catch (e: Throwable) {
                runOnUiThread {
                    result.error("NATIVE_TAGGER_FAILED", e.message, e.toString())
                }
            }
        }.start()
    }

    private fun setTextField(tag: Tag, key: FieldKey, value: String?) {
        if (value.isNullOrEmpty()) return
        runCatching { tag.deleteField(key) }
        tag.setField(key, value)
    }

    private data class StorageRoot(
        val file: File,
        val label: String?,
        val removable: Boolean?,
        val state: String?,
    )

    private fun listStorageRoots(): List<StorageRoot> {
        val roots = linkedMapOf<String, StorageRoot>()

        fun addRoot(file: File?, label: String? = null, removable: Boolean? = null, state: String? = null) {
            if (file == null) return
            val normalized = normalizedFile(file)
            if (!normalized.exists() || !normalized.isDirectory) return
            val path = normalized.path
            if (path == "/storage/emulated") return
            roots[path] = StorageRoot(normalized, label, removable, state)
        }

        val primary = Environment.getExternalStorageDirectory()
        addRoot(primary, "内部存储", false, Environment.getExternalStorageState())
        addStorageManagerRoots { file, label, removable, state ->
            addRoot(file, label, removable, state)
        }
        addExternalFilesRoots { file, label, removable, state ->
            addRoot(file, label, removable, state)
        }
        addMountedDirectoryChildren { file, label, removable, state ->
            addRoot(file, label, removable, state)
        }

        val primaryPath = normalizedFile(primary).path
        return roots.values.sortedWith(
            compareBy<StorageRoot> {
                when {
                    it.file.path == primaryPath -> 0
                    it.removable == true -> 1
                    else -> 2
                }
            }.thenBy { (it.label ?: it.file.name).lowercase(Locale.ROOT) },
        )
    }

    private fun addStorageManagerRoots(
        addRoot: (File?, String?, Boolean?, String?) -> Unit,
    ) {
        val storageManager = getSystemService(STORAGE_SERVICE) as? StorageManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            for (volume in storageManager.storageVolumes) {
                val directory = storageVolumeDirectory(volume)
                val label = storageVolumeLabel(volume, directory)
                addRoot(directory, label, volume.isRemovable, volume.state)
            }
            return
        }

        runCatching {
            val volumeClass = Class.forName("android.os.storage.StorageVolume")
            val getPath = volumeClass.getMethod("getPath")
            val isRemovable = volumeClass.getMethod("isRemovable")
            val getVolumeState = StorageManager::class.java.getMethod(
                "getVolumeState",
                String::class.java,
            )
            val volumeList = StorageManager::class.java
                .getMethod("getVolumeList")
                .invoke(storageManager)
            val length = Array.getLength(volumeList)
            for (index in 0 until length) {
                val volume = Array.get(volumeList, index)
                val path = getPath.invoke(volume) as? String ?: continue
                val removable = isRemovable.invoke(volume) as? Boolean
                val state = getVolumeState.invoke(storageManager, path) as? String
                addRoot(File(path), storageVolumeLabel(null, File(path)), removable, state)
            }
        }
    }

    private fun storageVolumeDirectory(volume: StorageVolume): File? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            volume.directory?.let { return it }
        }
        return runCatching {
            StorageVolume::class.java.getMethod("getPath").invoke(volume) as? String
        }.getOrNull()?.let(::File)
    }

    private fun storageVolumeLabel(volume: StorageVolume?, file: File?): String? {
        val path = file?.let { normalizedFile(it).path }
        if (path == normalizedFile(Environment.getExternalStorageDirectory()).path) {
            return "内部存储"
        }
        return volume?.let {
            runCatching { it.getDescription(this) }.getOrNull()
        }?.takeIf { it.isNotBlank() }
    }

    private fun addExternalFilesRoots(
        addRoot: (File?, String?, Boolean?, String?) -> Unit,
    ) {
        for (dir in getExternalFilesDirs(null)) {
            val path = dir?.absolutePath ?: continue
            val marker = "/Android/data/"
            val markerIndex = path.indexOf(marker)
            if (markerIndex <= 0) continue
            addRoot(File(path.substring(0, markerIndex)), null, null, null)
        }
    }

    private fun addMountedDirectoryChildren(
        addRoot: (File?, String?, Boolean?, String?) -> Unit,
    ) {
        val parentPaths = listOf(
            "/storage",
            "/mnt/media_rw",
            "/mnt/usb_storage",
            "/mnt/usbhost",
            "/mnt/udisk",
            "/storage/udisk",
        )
        for (parentPath in parentPaths) {
            val parent = File(parentPath)
            val children = parent.listFiles() ?: continue
            for (child in children) {
                if (!child.isDirectory || child.name == "self") continue
                if (parentPath == "/storage" && child.name == "emulated") {
                    addRoot(File(child, "0"), "内部存储", false, null)
                    continue
                }
                if (child.name == "emulated") continue
                addRoot(child, storageRootFallbackLabel(child), null, null)
            }
        }
    }

    private fun storageRootFallbackLabel(file: File): String? {
        val name = file.name
        if (name.isBlank()) return null
        val looksLikeVolumeId = Regex("^[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}$").matches(name)
        return if (looksLikeVolumeId) "USB 存储 $name" else null
    }

    private fun listDirectoryChildren(path: String, includeFiles: Boolean): List<File> {
        val directory = normalizedFile(File(path))
        if (!directory.exists() || !directory.isDirectory) {
            throw IllegalArgumentException("directory does not exist: $path")
        }
        val children = directory.listFiles()
            ?: throw IllegalStateException("directory is not readable: $path")
        return children
            .asSequence()
            .filter {
                (it.isDirectory || (includeFiles && it.isFile)) &&
                    it.canRead() && !it.name.startsWith(".")
            }
            .map { normalizedFile(it) }
            .distinctBy { it.path }
            .sortedWith(compareBy<File> { !it.isDirectory }.thenBy { it.name.lowercase(Locale.ROOT) })
            .toList()
    }

    private fun storageEntry(
        file: File,
        isRoot: Boolean,
        label: String? = null,
        removable: Boolean? = null,
        state: String? = null,
    ): Map<String, Any?> {
        val normalized = normalizedFile(file)
        return mapOf(
            "path" to normalized.path,
            "name" to storageDisplayName(normalized, label),
            "isDirectory" to normalized.isDirectory,
            "isRoot" to isRoot,
            "isRemovable" to removable,
            "canRead" to normalized.canRead(),
            "canWrite" to normalized.canWrite(),
            "totalBytes" to normalized.totalSpace,
            "freeBytes" to normalized.freeSpace,
            "state" to state,
        )
    }

    private fun storageDisplayName(file: File, label: String?): String {
        label?.takeIf { it.isNotBlank() }?.let { return it }
        val primaryPath = normalizedFile(Environment.getExternalStorageDirectory()).path
        if (file.path == primaryPath) return "内部存储"
        return file.name.takeIf { it.isNotBlank() } ?: file.path
    }

    private fun normalizedFile(file: File): File {
        return runCatching { file.canonicalFile }.getOrDefault(file.absoluteFile)
    }

    private fun applyEdgeToEdgeSystemBars() {
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
        WindowCompat.setDecorFitsSystemWindows(window, false)
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility =
            window.decorView.systemUiVisibility or
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
    }

    private fun applyHighestRefreshRate() {
        val display = currentDisplay() ?: return
        val bestMode = highestRefreshMode(display)
        val refreshRate = bestMode?.refreshRate ?: display.refreshRate
        if (refreshRate <= 0f) return

        val attrs = window.attributes
        var changed = false
        if (bestMode != null && attrs.preferredDisplayModeId != bestMode.modeId) {
            attrs.preferredDisplayModeId = bestMode.modeId
            changed = true
        }
        if (abs(attrs.preferredRefreshRate - refreshRate) > 0.1f) {
            attrs.preferredRefreshRate = refreshRate
            changed = true
        }
        if (changed) window.attributes = attrs

        requestFlutterSurfaceFrameRate(refreshRate)
        requestDecorFrameRate(refreshRate)
        configureFrameRatePowerHints()
    }

    // Some OEM builds and ARR (adaptive refresh rate) devices ignore the
    // window-level preferredDisplayModeId/preferredRefreshRate unless the
    // content surface itself votes for a rate. Flutter renders into its own
    // SurfaceView surface and never casts that vote, so those devices keep
    // the panel at 60Hz — do it on the engine's surface ourselves.
    private fun requestFlutterSurfaceFrameRate(refreshRate: Float) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        voteFlutterSurfaceFrameRate(refreshRate)
        // The Flutter surface may not exist yet during onCreate/onResume;
        // retry once the decor view has gone through layout.
        window.decorView.post { voteFlutterSurfaceFrameRate(refreshRate) }
    }

    private fun voteFlutterSurfaceFrameRate(refreshRate: Float) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val surface = findSurfaceView(window.decorView)?.holder?.surface ?: return
        if (!surface.isValid) return
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                surface.setFrameRate(
                    refreshRate,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                    Surface.CHANGE_FRAME_RATE_ALWAYS,
                )
            } else {
                surface.setFrameRate(
                    refreshRate,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                )
            }
        }
    }

    private fun findSurfaceView(view: View): SurfaceView? {
        if (view is SurfaceView) return view
        if (view is ViewGroup) {
            for (index in 0 until view.childCount) {
                findSurfaceView(view.getChildAt(index))?.let { return it }
            }
        }
        return null
    }

    // The system (power saving, other apps' votes, fold/rotate) can silently
    // switch the display mode back; re-assert our preference when that
    // happens. applyHighestRefreshRate only rewrites attributes on an actual
    // delta, so this does not loop.
    private fun registerDisplayListener() {
        if (displayListener != null) return
        val manager = getSystemService(DISPLAY_SERVICE) as? DisplayManager ?: return
        val listener = object : DisplayManager.DisplayListener {
            override fun onDisplayAdded(displayId: Int) {}

            override fun onDisplayRemoved(displayId: Int) {}

            override fun onDisplayChanged(displayId: Int) {
                if (displayId == currentDisplay()?.displayId) {
                    applyHighestRefreshRate()
                    window.decorView.post { screenCorners?.refresh() }
                }
            }
        }
        displayListener = listener
        manager.registerDisplayListener(listener, Handler(Looper.getMainLooper()))
    }

    private fun unregisterDisplayListener() {
        val listener = displayListener ?: return
        displayListener = null
        (getSystemService(DISPLAY_SERVICE) as? DisplayManager)
            ?.unregisterDisplayListener(listener)
    }

    @Suppress("DEPRECATION")
    private fun currentDisplay(): Display? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display ?: window.decorView.display
        } else {
            windowManager.defaultDisplay
        }
    }

    private fun highestRefreshMode(display: Display): Display.Mode? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        val currentMode = display.mode ?: return null
        return display.supportedModes
            .filter {
                it.physicalWidth == currentMode.physicalWidth &&
                    it.physicalHeight == currentMode.physicalHeight
            }
            .maxByOrNull { it.refreshRate }
    }

    private fun requestDecorFrameRate(refreshRate: Float) {
        if (Build.VERSION.SDK_INT < 35) return
        runCatching {
            window.decorView.javaClass
                .getMethod("setRequestedFrameRate", Float::class.javaPrimitiveType)
                .invoke(window.decorView, refreshRate)
        }
    }

    private fun configureFrameRatePowerHints() {
        if (Build.VERSION.SDK_INT < 35) return
        runCatching {
            window.javaClass
                .getMethod("setFrameRatePowerSavingsBalanced", Boolean::class.javaPrimitiveType)
                .invoke(window, false)
        }
        runCatching {
            window.javaClass
                .getMethod("setFrameRateBoostOnTouchEnabled", Boolean::class.javaPrimitiveType)
                .invoke(window, true)
        }
    }
}
