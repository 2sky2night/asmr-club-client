package com.example.asmr_club_client

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import java.io.File
import androidx.documentfile.provider.DocumentFile
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    companion object {
        private val crashLoggerInstalled = AtomicBoolean(false)
    }

    private val CHANNEL = "com.example.asmr_club_client/path_resolver"
    private val SCAN_EVENT_CHANNEL = "com.example.asmr_club_client/scan_progress"
    private val PICK_DIR_REQUEST_CODE = 1001
    private var resultCallback: MethodChannel.Result? = null
    private var scanEventSink: EventChannel.EventSink? = null
    private var savedDirUri: Uri? = null // 保存用户选择的目录 URI
    // 【性能优化】使用线程池并行处理耗时的 SAF 读取操作
    private val executor = Executors.newFixedThreadPool(4)
    // 【性能优化】缓存 DocumentFile 引用，避免重复进行耗时的路径解析
    private val docFileCache = mutableMapOf<String, DocumentFile?>()
    // 【核心优化】缓存目录级别的元数据，避免重复读取 entry.json
    private val metaCache = mutableMapOf<String, Map<String, Any>>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        DiagnosticLogger.initialize(applicationContext)
        installCrashLogger()
        restorePersistedDirectoryUri()
        DiagnosticLogger.info("native.activity.created")
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "selectDirectory" -> {
                    resultCallback = result
                    openDirectoryPicker()
                }
                "getStorageAccessInfo" -> {
                    result.success(getStorageAccessInfo())
                }
                "listDirectoriesNative" -> {
                    listDirectoriesNative(call.argument<String>("path"), result)
                }
                "clearSavedDirectory" -> {
                    savedDirUri = null
                    docFileCache.clear()
                    result.success(null)
                }
                "listFilesNative" -> {
                    val path = call.argument<String>("path")
                    result.success(listFilesNative(path))
                }
                "readEntryJsonNative" -> {
                    val path = call.argument<String>("path")
                    result.success(readEntryJsonNative(path))
                }
                "getPlayableUri" -> {
                    val path = call.argument<String>("path")
                    result.success(getPlayableUri(path))
                }
                "setDiagnosticSessionId" -> {
                    val sessionId = call.argument<String>("sessionId")
                    if (!sessionId.isNullOrEmpty()) {
                        DiagnosticLogger.setSessionId(sessionId)
                    }
                    result.success(null)
                }
                "getDiagnosticDeviceInfo" -> {
                    result.success(DiagnosticLogger.deviceInfo())
                }
                "scanBilibiliCacheNative" -> {
                    val path = call.argument<String>("path")
                    // 【性能修复】在后台线程执行扫描，避免阻塞 Android 主线程导致 UI 卡死
                    Thread {
                        val resultList = scanBilibiliCacheNative(path)
                        runOnUiThread {
                            result.success(resultList)
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, SCAN_EVENT_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    scanEventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    scanEventSink = null
                }
            }
        )
    }

    private fun installCrashLogger() {
        if (!crashLoggerInstalled.compareAndSet(false, true)) return
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            try {
                DiagnosticLogger.fatal(
                    "native.uncaught",
                    message = "Android 未捕获异常",
                    error = throwable,
                    data = mapOf("thread" to thread.name)
                )
            } catch (_: Exception) {
            }
            previous?.uncaughtException(thread, throwable)
                ?: android.os.Process.killProcess(android.os.Process.myPid())
        }
    }

    private fun scanBilibiliCacheNative(rootPath: String?): List<Map<String, Any>> {
        val logger = DiagnosticLogger
        if (rootPath.isNullOrEmpty()) {
            logger.warning("native.scan.invalid_root", data = mapOf("reason" to "empty"))
            return emptyList()
        }
        val resultList = mutableListOf<Map<String, Any>>()
        val processedPaths = mutableSetOf<String>()
        docFileCache.clear() // 每次扫描前清空缓存
        val rootKind = if (rootPath.startsWith("content://")) "saf" else "file"
        logger.info(
            "native.scan.start",
            data = mapOf(
                "rootHash" to logger.pathHash(rootPath),
                "rootKind" to rootKind,
                "hasSavedDirUri" to (savedDirUri != null),
                "hasAllFilesAccess" to hasAllFilesAccess(),
                "depthLimit" to 8
            )
        )
        
        try {
            if (rootKind == "saf") {
                val treeUri = Uri.parse(rootPath)
                if (!DocumentsContract.isTreeUri(treeUri)) {
                    logger.warning(
                        "native.scan.saf_invalid_tree_uri",
                        data = mapOf("rootHash" to logger.pathHash(rootPath))
                    )
                } else {
                    val rootDoc = DocumentFile.fromTreeUri(this, treeUri)
                    if (rootDoc == null || !rootDoc.exists() || !rootDoc.isDirectory) {
                        logger.warning(
                            "native.scan.saf_root_unavailable",
                            data = mapOf(
                                "rootHash" to logger.pathHash(rootPath),
                                "exists" to (rootDoc?.exists() == true),
                                "isDirectory" to (rootDoc?.isDirectory == true)
                            )
                        )
                    } else {
                        scanDocumentDirectory(
                            rootDoc,
                            resultList,
                            processedPaths,
                            0,
                            emptyList(),
                            emptyList()
                        )
                    }
                }
            } else {
                val rootFile = File(rootPath)
                if (rootFile.exists() && rootFile.isDirectory) {
                    scanDirectoryRecursive(rootFile, rootPath, resultList, processedPaths, 0)
                } else {
                    logger.warning(
                        "native.scan.root_unavailable",
                        data = mapOf(
                            "rootHash" to logger.pathHash(rootPath),
                            "exists" to rootFile.exists(),
                            "isDirectory" to rootFile.isDirectory
                        )
                    )
                }
            }
        } catch (e: Exception) {
            logger.error(
                "native.scan.failed",
                message = "原生扫描异常",
                error = e,
                data = mapOf("rootHash" to logger.pathHash(rootPath))
            )
        }
        
        logger.info(
            "native.scan.completed",
            data = mapOf(
                "rootHash" to logger.pathHash(rootPath),
                "resultCount" to resultList.size
            )
        )
        return resultList
    }

    private fun scanDocumentDirectory(
        dir: DocumentFile,
        resultList: MutableList<Map<String, Any>>,
        processedPaths: MutableSet<String>,
        depth: Int,
        ancestorMetas: List<Map<String, Any>>,
        parentNames: List<String>
    ) {
        val logger = DiagnosticLogger
        if (depth > 8) {
            logger.warning(
                "native.scan.depth_limit",
                data = mapOf(
                    "dirHash" to logger.pathHash(dir.uri.toString()),
                    "depth" to depth
                )
            )
            return
        }

        val children = try {
            dir.listFiles()
        } catch (e: Exception) {
            logger.warning(
                "native.scan.saf_directory_list_failed",
                error = e,
                data = mapOf(
                    "dirHash" to logger.pathHash(dir.uri.toString()),
                    "depth" to depth
                )
            )
            return
        }

        val currentMeta = readSafEntryMetadata(children)
        val metaChain = (listOfNotNull(currentMeta) + ancestorMetas).take(3)
        val hasAudioM4s = children.any {
            it.isFile && it.name?.equals("audio.m4s", ignoreCase = true) == true
        }

        for (child in children) {
            val name = child.name ?: continue
            if (child.isDirectory) {
                if (isSafSystemDirectory(name, parentNames)) {
                    logger.debug(
                        "native.scan.system_directory_skipped",
                        data = mapOf(
                            "dirHash" to logger.pathHash(child.uri.toString()),
                            "depth" to depth
                        )
                    )
                    continue
                }
                scanDocumentDirectory(
                    child,
                    resultList,
                    processedPaths,
                    depth + 1,
                    metaChain,
                    (parentNames + name).takeLast(2)
                )
            } else {
                val lowerName = name.lowercase()
                if (lowerName == "audio.m4s" || lowerName.endsWith(".mp3")) {
                    if (lowerName.endsWith(".mp3") && hasAudioM4s) {
                        logger.debug(
                            "native.scan.audio.skipped",
                            data = mapOf(
                                "mediaHash" to logger.pathHash(child.uri.toString()),
                                "reason" to "prefer_audio_m4s"
                            )
                        )
                        continue
                    }
                    addSafAudioResult(
                        child,
                        name,
                        metaChain,
                        resultList,
                        processedPaths
                    )
                }
            }
        }
    }

    private fun readSafEntryMetadata(children: Array<DocumentFile>): Map<String, Any>? {
        val logger = DiagnosticLogger
        val entryDoc = children.firstOrNull {
            it.isFile && it.name?.equals("entry.json", ignoreCase = true) == true
        } ?: return null

        return try {
            val content = contentResolver.openInputStream(entryDoc.uri)
                ?.bufferedReader()
                ?.use { it.readText() }
                ?: return null
            val json = JSONObject(content)
            val title = json.optString("title")
            if (title.isEmpty()) {
                logger.warning(
                    "native.scan.saf_entry_json.empty_title",
                    data = mapOf("dirHash" to logger.pathHash(entryDoc.uri.toString()))
                )
                null
            } else {
                mapOf(
                    "title" to title,
                    "owner_name" to json.optString("owner_name"),
                    "cover" to json.optString("cover")
                )
            }
        } catch (e: Exception) {
            logger.warning(
                "native.scan.saf_entry_json.failed",
                message = "SAF entry.json 读取或解析失败",
                error = e,
                data = mapOf("dirHash" to logger.pathHash(entryDoc.uri.toString()))
            )
            null
        }
    }

    private fun addSafAudioResult(
        audioDoc: DocumentFile,
        audioName: String,
        metaChain: List<Map<String, Any>>,
        resultList: MutableList<Map<String, Any>>,
        processedPaths: MutableSet<String>
    ) {
        val logger = DiagnosticLogger
        val audioUri = audioDoc.uri.toString()
        if (!processedPaths.add(audioUri)) {
            logger.debug(
                "native.scan.audio.duplicate",
                data = mapOf("mediaHash" to logger.pathHash(audioUri))
            )
            return
        }

        val meta = metaChain.firstOrNull()
        val fallbackTitle = audioName.substringBeforeLast('.', audioName)
        val title = (meta?.get("title") as? String)?.takeIf { it.isNotBlank() }
            ?: fallbackTitle
        val author = (meta?.get("owner_name") as? String)?.takeIf { it.isNotBlank() }
            ?: "本地音乐"
        val musicMap = mutableMapOf<String, Any>(
            "path" to audioUri,
            "title" to title,
            "author" to author
        )
        val cover = meta?.get("cover") as? String
        if (!cover.isNullOrBlank()) {
            musicMap["cover"] = cover
        }
        resultList.add(musicMap)
        logger.debug(
            "native.scan.saf_audio.selected",
            data = mapOf(
                "mediaHash" to logger.pathHash(audioUri),
                "audioType" to if (audioName.equals("audio.m4s", ignoreCase = true)) {
                    "audio.m4s"
                } else {
                    "mp3"
                },
                "hasMeta" to (meta != null),
                "hasTitle" to (meta?.get("title") != null),
                "hasAuthor" to (meta?.get("owner_name") != null),
                "hasCover" to (cover != null)
            )
        )
        runOnUiThread {
            scanEventSink?.success(musicMap)
        }
    }

    private fun isSafSystemDirectory(name: String, parentNames: List<String>): Boolean {
        val parentIsAndroid = parentNames.lastOrNull()
            ?.equals("Android", ignoreCase = true) == true
        return parentIsAndroid && name.equals("obb", ignoreCase = true)
    }

    private fun scanDirectoryRecursive(
        dir: File,
        rootPath: String,
        resultList: MutableList<Map<String, Any>>,
        processedPaths: MutableSet<String>,
        depth: Int,
        currentDoc: DocumentFile? = null // 【核心优化】传入当前目录的 SAF 引用
    ) {
        val logger = DiagnosticLogger
        val dirHash = logger.pathHash(dir.absolutePath)
        if (depth > 8) {
            logger.warning(
                "native.scan.depth_limit",
                data = mapOf("dirHash" to dirHash, "depth" to depth)
            )
            return
        }
        
        // 1. 尝试获取当前目录的 SAF 引用（如果上层没传下来，则尝试从缓存或根路径解析）
        var docForThisDir = currentDoc
        if (docForThisDir == null && savedDirUri != null) {
            val dirPath = dir.absolutePath
            if (docFileCache.containsKey(dirPath)) {
                docForThisDir = docFileCache[dirPath]
            } else {
                // 兜底：通过路径解析（仅在没有引用时发生）
                val rootPathResolved = resolveRealPath(savedDirUri!!)
                if (rootPathResolved != null && dirPath.startsWith(rootPathResolved)) {
                    val relativePath = dirPath.substring(rootPathResolved.length).trim('/')
                    var tempDoc = DocumentFile.fromTreeUri(this, savedDirUri!!)
                    for (part in relativePath.split('/')) {
                        tempDoc = tempDoc?.findFile(part)
                    }
                    docForThisDir = tempDoc
                    if (docForThisDir != null) docFileCache[dirPath] = docForThisDir
                }
            }
        }
        if (docForThisDir == null && savedDirUri != null) {
            logger.debug(
                "native.scan.doc_unavailable",
                data = mapOf("dirHash" to dirHash, "depth" to depth)
            )
        }

        var entryContent: String? = null
        var entrySource = "saf"

        // 2. 优先使用 SAF 引用读取 entry.json（极速）
        if (docForThisDir != null) {
            val entryDoc = docForThisDir.findFile("entry.json")
            if (entryDoc != null && entryDoc.canRead()) {
                try {
                    val inputStream = contentResolver.openInputStream(entryDoc.uri)
                    entryContent = inputStream?.bufferedReader()?.use { it.readText() }
                    inputStream?.close()
                } catch (e: Exception) {
                    logger.warning(
                        "native.scan.entry_json.failed",
                        message = "entry.json 读取或解析失败",
                        error = e,
                        data = mapOf("dirHash" to dirHash)
                    )
                }
            } else if (entryDoc != null) {
                logger.warning(
                    "native.scan.entry_json.unreadable",
                    data = mapOf("dirHash" to dirHash)
                )
            }
        }

        if (entryContent.isNullOrEmpty()) {
            val entryFile = File(dir, "entry.json")
            if (entryFile.exists() && entryFile.canRead()) {
                try {
                    entryContent = entryFile.readText()
                    entrySource = "file"
                } catch (e: Exception) {
                    logger.warning(
                        "native.scan.entry_json.file_failed",
                        message = "entry.json 文件读取失败",
                        error = e,
                        data = mapOf("dirHash" to dirHash)
                    )
                }
            }
        }

        if (!entryContent.isNullOrEmpty()) {
            try {
                val json = JSONObject(entryContent)
                val title = json.optString("title")
                if (title.isNotEmpty()) {
                    metaCache[dir.absolutePath] = mapOf(
                        "title" to title,
                        "owner_name" to json.optString("owner_name"),
                        "cover" to json.optString("cover")
                    )
                    logger.debug(
                        "native.scan.entry_json.parsed",
                        data = mapOf(
                            "dirHash" to dirHash,
                            "source" to entrySource,
                            "hasTitle" to true,
                            "hasOwner" to json.optString("owner_name").isNotEmpty(),
                            "hasCover" to json.optString("cover").isNotEmpty()
                        )
                    )
                } else {
                    logger.warning(
                        "native.scan.entry_json.empty_title",
                        data = mapOf("dirHash" to dirHash)
                    )
                }
            } catch (e: Exception) {
                logger.warning(
                    "native.scan.entry_json.failed",
                    message = "entry.json 读取或解析失败",
                    error = e,
                    data = mapOf("dirHash" to dirHash)
                )
            }
        }

        val files = dir.listFiles()
        if (files == null) {
            logger.warning(
                "native.scan.directory_list_failed",
                data = mapOf("dirHash" to dirHash, "depth" to depth)
            )
            return
        }
        for (file in files) {
            if (file.isDirectory) {
                if (file.absolutePath.startsWith(rootPath) && !isSystemDirectory(file.absolutePath)) {
                    // 3. 递归时，将子目录的 DocumentFile 引用传下去
                    val childDoc = docForThisDir?.findFile(file.name)
                    scanDirectoryRecursive(file, rootPath, resultList, processedPaths, depth + 1, childDoc)
                } else if (isSystemDirectory(file.absolutePath)) {
                    logger.debug(
                        "native.scan.system_directory_skipped",
                        data = mapOf(
                            "dirHash" to logger.pathHash(file.absolutePath),
                            "depth" to depth
                        )
                    )
                }
            } else {
                val lowerName = file.name.lowercase()
                if (lowerName.endsWith(".mp3") || lowerName == "audio.m4s") {
                    processAudioFileWithMetaFast(file, resultList, processedPaths)
                }
            }
        }
    }

    /**
     * 快速处理音频文件，直接从内存缓存获取元数据
     */
    private fun processAudioFileWithMetaFast(
        audioFile: File,
        resultList: MutableList<Map<String, Any>>,
        processedPaths: MutableSet<String>
    ) {
        val logger = DiagnosticLogger
        val audioPath = audioFile.absolutePath
        val audioHash = logger.pathHash(audioPath)
        if (processedPaths.contains(audioPath)) {
            logger.debug(
                "native.scan.audio.duplicate",
                data = mapOf("mediaHash" to audioHash)
            )
            return
        }

        var bestAudioPath: String? = null
        var meta: Map<String, Any>? = null

        // 1. 确定音频路径
        if (audioFile.name.lowercase() == "audio.m4s") {
            bestAudioPath = audioPath
        } else if (audioFile.name.lowercase().endsWith(".mp3")) {
            val potentialM4s = File(audioFile.parentFile, "audio.m4s")
            if (!potentialM4s.exists()) {
                bestAudioPath = audioPath
            }
        }

        if (bestAudioPath == null) {
            logger.debug(
                "native.scan.audio.skipped",
                data = mapOf(
                    "mediaHash" to audioHash,
                    "reason" to "prefer_audio_m4s"
                )
            )
            return
        }

        // 2. 从当前目录或父目录缓存中查找元数据
        var currentDir: File? = audioFile.parentFile
        var metaSource = "fallback"
        var metaDepth = 0
        for (i in 0..2) {
            if (currentDir == null) break
            val dirPath = currentDir.absolutePath
            if (metaCache.containsKey(dirPath)) {
                meta = metaCache[dirPath]
                metaSource = "entry_json"
                metaDepth = i
                break
            }
            currentDir = currentDir.parentFile
        }

        // 3. 添加到结果列表并推送进度
        processedPaths.add(bestAudioPath)
        val musicMap = mutableMapOf<String, Any>(
            "path" to bestAudioPath,
            "title" to (meta?.get("title") ?: audioFile.nameWithoutExtension),
            "author" to (meta?.get("owner_name") ?: "本地音乐")
        )
        if (meta?.get("cover") is String && (meta["cover"] as String).isNotEmpty()) {
            musicMap["cover"] = meta["cover"] as String
        }
        resultList.add(musicMap)
        logger.debug(
            "native.scan.audio.selected",
            data = mapOf(
                "mediaHash" to audioHash,
                "audioType" to if (audioFile.name.lowercase() == "audio.m4s") "audio.m4s" else "mp3",
                "metaSource" to metaSource,
                "metaDepth" to metaDepth,
                "hasTitle" to (meta?.get("title") != null),
                "hasAuthor" to (meta?.get("owner_name") != null),
                "hasCover" to (meta?.get("cover") != null)
            )
        )
        
        // 【UI 优化】实时推送扫描进度到 Dart 层
        runOnUiThread {
            scanEventSink?.success(musicMap)
        }
    }


    /**
     * 通过 SAF 读取文件内容，并缓存 DocumentFile 引用以加速后续查找。
     */
    private fun readEntryJsonViaSAF(absolutePath: String): String? {
        val logger = DiagnosticLogger
        if (savedDirUri == null) {
            logger.warning(
                "native.saf.entry_json.no_tree_uri",
                data = mapOf("mediaHash" to logger.pathHash(absolutePath))
            )
            return null
        }
        
        // 先查缓存
        if (docFileCache.containsKey(absolutePath)) {
            val cachedDoc = docFileCache[absolutePath]
            if (cachedDoc != null && cachedDoc.canRead()) {
                try {
                    val inputStream = contentResolver.openInputStream(cachedDoc.uri)
                    return inputStream?.bufferedReader()?.use { it.readText() }
                } catch (e: Exception) {
                    logger.warning(
                        "native.saf.entry_json.cache_read_failed",
                        error = e,
                        data = mapOf("mediaHash" to logger.pathHash(absolutePath))
                    )
                }
            }
        }

        try {
            val rootPath = resolveRealPath(savedDirUri!!)
            if (rootPath != null && absolutePath.startsWith(rootPath)) {
                val relativePath = absolutePath.substring(rootPath.length).trim('/')
                var currentDoc = DocumentFile.fromTreeUri(this, savedDirUri!!)
                
                // 优化：尝试从父目录缓存中恢复，减少查找步数
                val parentPath = absolutePath.substring(0, absolutePath.lastIndexOf('/'))
                if (docFileCache.containsKey(parentPath)) {
                    currentDoc = docFileCache[parentPath]
                }

                if (currentDoc != null) {
                    for (part in relativePath.split('/')) {
                        currentDoc = currentDoc?.findFile(part)
                        if (currentDoc == null) break
                    }
                }
                
                if (currentDoc != null && currentDoc.canRead()) {
                    docFileCache[absolutePath] = currentDoc // 存入缓存
                    val inputStream = contentResolver.openInputStream(currentDoc.uri)
                    val content = inputStream?.bufferedReader()?.use { it.readText() }
                    inputStream?.close()
                    logger.debug(
                        "native.saf.entry_json.read",
                        data = mapOf("mediaHash" to logger.pathHash(absolutePath))
                    )
                    return content
                }
            }
        } catch (e: Exception) {
            logger.warning(
                "native.saf.entry_json.failed",
                error = e,
                data = mapOf("mediaHash" to logger.pathHash(absolutePath))
            )
        }
        return null
    }

    private fun isSystemDirectory(path: String): Boolean {
        val lowerPath = path.lowercase()
        return lowerPath.startsWith("/system") ||
               lowerPath.startsWith("/proc") ||
               lowerPath.startsWith("/sys") ||
               lowerPath.startsWith("/dev") ||
               lowerPath.contains("/android/obb/") ||
               lowerPath.endsWith("/android/obb")
    }

    private fun hasAllFilesAccess(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.R ||
            Environment.isExternalStorageManager()
    }

    private fun getStorageAccessInfo(): Map<String, Any> {
        val sdkInt = Build.VERSION.SDK_INT
        val usesSaf = sdkInt >= Build.VERSION_CODES.R
        val accessMode = if (usesSaf) "saf" else "legacy_file"
        val allFilesGranted = hasAllFilesAccess()
        val roots = getStorageRoots()
        DiagnosticLogger.info(
            "native.storage_access.info",
            data = mapOf(
                "sdkInt" to sdkInt,
                "usesSaf" to usesSaf,
                "accessMode" to accessMode,
                "requiresAllFilesAccess" to false,
                "hasAllFilesAccess" to allFilesGranted,
                "rootCount" to roots.size
            )
        )
        return mapOf(
            "sdkInt" to sdkInt,
            "usesSaf" to usesSaf,
            "accessMode" to accessMode,
            "requiresAllFilesAccess" to false,
            "hasAllFilesAccess" to allFilesGranted,
            "roots" to roots
        )
    }

    private fun getStorageRoots(): List<Map<String, String>> {
        val roots = mutableListOf<Map<String, String>>()
        val seenPaths = mutableSetOf<String>()

        fun addRoot(path: String?, label: String) {
            if (path.isNullOrEmpty()) return
            val canonicalPath = try {
                File(path).canonicalPath
            } catch (e: Exception) {
                path
            }
            if (seenPaths.add(canonicalPath)) {
                roots.add(mapOf("path" to canonicalPath, "label" to label))
            }
        }

        addRoot(Environment.getExternalStorageDirectory().absolutePath, "内部存储")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val storageManager = getSystemService(Context.STORAGE_SERVICE) as? StorageManager
            storageManager?.storageVolumes?.forEachIndexed { index, volume ->
                val description = try {
                    volume.getDescription(this)
                } catch (e: Exception) {
                    null
                }
                val label = if (volume.isPrimary) {
                    "内部存储"
                } else if (!description.isNullOrBlank()) {
                    description
                } else {
                    "存储卡 ${index + 1}"
                }
                addRoot(volume.directory?.absolutePath, label)
            }
        }

        return roots
    }

    private fun getStorageRootPaths(): List<String> {
        return getStorageRoots().mapNotNull { it["path"] }
    }

    private fun isPathWithinRoots(file: File, rootPaths: List<String>): Boolean {
        val canonicalPath = try {
            file.canonicalPath
        } catch (e: Exception) {
            return false
        }
        return rootPaths.any { rootPath ->
            canonicalPath == rootPath || canonicalPath.startsWith("$rootPath/")
        }
    }

    private fun listDirectoriesNative(path: String?, result: MethodChannel.Result) {
        val logger = DiagnosticLogger
        if (path.isNullOrEmpty()) {
            result.error("INVALID_PATH", "目录路径为空", null)
            return
        }

        Thread {
            try {
                val directory = File(path)
                val canonicalPath = try {
                    directory.canonicalPath
                } catch (e: Exception) {
                    path
                }
                val lowerCanonicalPath = canonicalPath.lowercase()
                val isRestrictedPath =
                    lowerCanonicalPath.contains("/android/data/") ||
                        lowerCanonicalPath.endsWith("/android/data") ||
                        lowerCanonicalPath.contains("/android/obb/") ||
                        lowerCanonicalPath.endsWith("/android/obb")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                    !Environment.isExternalStorageManager() &&
                    isRestrictedPath
                ) {
                    logger.warning(
                        "native.directory_browser.access_denied",
                        data = mapOf("dirHash" to logger.pathHash(path))
                    )
                    runOnUiThread {
                        result.error(
                            "ACCESS_DENIED",
                            "无法读取该目录，请确认已开启所有文件访问权限",
                            null
                        )
                    }
                    return@Thread
                }

                val rootPaths = getStorageRootPaths()
                if (!directory.exists() || !directory.isDirectory) {
                    runOnUiThread {
                        result.error("NOT_DIRECTORY", "目录不存在或不是文件夹", null)
                    }
                    return@Thread
                }
                if (!isPathWithinRoots(directory, rootPaths)) {
                    logger.warning(
                        "native.directory_browser.out_of_bounds",
                        data = mapOf("dirHash" to logger.pathHash(path))
                    )
                    runOnUiThread {
                        result.error("OUT_OF_BOUNDS", "目录不在可访问的存储范围内", null)
                    }
                    return@Thread
                }

                val files = directory.listFiles()
                if (files == null) {
                    logger.warning(
                        "native.directory_browser.list_failed",
                        data = mapOf("dirHash" to logger.pathHash(path))
                    )
                    runOnUiThread {
                        result.error(
                            "ACCESS_DENIED",
                            "无法读取该目录，请确认已开启所有文件访问权限",
                            null
                        )
                    }
                    return@Thread
                }

                val directories = files
                    .filter { it.isDirectory && isPathWithinRoots(it, rootPaths) }
                    .sortedBy { it.name.lowercase() }
                    .map { mapOf("name" to it.name, "path" to it.absolutePath) }

                logger.debug(
                    "native.directory_browser.listed",
                    data = mapOf(
                        "dirHash" to logger.pathHash(path),
                        "count" to directories.size
                    )
                )
                runOnUiThread {
                    result.success(directories)
                }
            } catch (e: SecurityException) {
                logger.warning(
                    "native.directory_browser.security_denied",
                    error = e,
                    data = mapOf("dirHash" to logger.pathHash(path))
                )
                runOnUiThread {
                    result.error(
                        "ACCESS_DENIED",
                        "无法读取该目录，请确认已开启所有文件访问权限",
                        null
                    )
                }
            } catch (e: Exception) {
                logger.warning(
                    "native.directory_browser.failed",
                    error = e,
                    data = mapOf("dirHash" to logger.pathHash(path))
                )
                runOnUiThread {
                    result.error("LIST_FAILED", e.message ?: "读取目录失败", null)
                }
            }
        }.start()
    }

    private fun listFilesNative(path: String?): List<Map<String, Any>> {
        val logger = DiagnosticLogger
        val resultList = mutableListOf<Map<String, Any>>()
        if (path.isNullOrEmpty()) {
            logger.warning("native.list_files.empty_path")
            return resultList
        }
        
        // 尝试使用 DocumentFile (SAF) 方式
        if (savedDirUri != null) {
            try {
                val parentDoc = DocumentFile.fromTreeUri(this, savedDirUri!!)
                val rootPath = resolveRealPath(savedDirUri!!)
                if (rootPath != null && path.startsWith(rootPath)) {
                    val relativePath = path.substring(rootPath.length).trim('/')
                    var currentDoc = parentDoc
                    if (relativePath.isNotEmpty()) {
                        for (part in relativePath.split('/')) {
                            currentDoc = currentDoc?.findFile(part)
                        }
                    }
                    
                    if (currentDoc != null && currentDoc.isDirectory) {
                        currentDoc.listFiles().forEach { doc ->
                            resultList.add(mapOf(
                                "name" to (doc.name ?: "unknown"),
                                "path" to path + "/" + doc.name,
                                "isDirectory" to doc.isDirectory
                            ))
                        }
                        logger.debug(
                            "native.list_files.saf.completed",
                            data = mapOf(
                                "dirHash" to logger.pathHash(path),
                                "count" to resultList.size
                            )
                        )
                        return resultList
                    }
                }
            } catch (e: Exception) {
                logger.warning(
                    "native.list_files.saf.failed",
                    error = e,
                    data = mapOf("dirHash" to logger.pathHash(path))
                )
            }
        }

        // 兜底：使用传统 File 方式
        try {
            val dir = File(path)
            if (dir.exists() && dir.isDirectory) {
                dir.listFiles()?.forEach { file ->
                    resultList.add(mapOf(
                        "name" to file.name,
                        "path" to file.absolutePath,
                        "isDirectory" to file.isDirectory
                    ))
                }
                logger.debug(
                    "native.list_files.file.completed",
                    data = mapOf(
                        "dirHash" to logger.pathHash(path),
                        "count" to resultList.size
                    )
                )
            }
        } catch (e: Exception) {
            logger.warning(
                "native.list_files.file.failed",
                error = e,
                data = mapOf("dirHash" to logger.pathHash(path))
            )
        }
        return resultList
    }

    private fun getPlayableUri(path: String?): String? {
        val logger = DiagnosticLogger
        if (path.isNullOrEmpty()) {
            logger.warning("native.playable_uri.empty_path")
            return null
        }
        val mediaHash = logger.pathHash(path)
        logger.info(
            "native.playable_uri.start",
            data = mapOf(
                "mediaHash" to mediaHash,
                "hasSavedDirUri" to (savedDirUri != null)
            )
        )
        if (path.startsWith("content://")) {
            val contentUri = Uri.parse(path)
            logger.info(
                "native.playable_uri.direct_content",
                data = mapOf(
                    "mediaHash" to mediaHash,
                    "scheme" to contentUri.scheme,
                    "hasPersistedRead" to hasPersistedTreePermission(contentUri)
                )
            )
            return path
        }
        if (savedDirUri != null) {
            try {
                val rootPath = resolveRealPath(savedDirUri!!)
                if (rootPath != null && path.startsWith(rootPath)) {
                    val relativePath = path.substring(rootPath.length).trim('/')
                    var currentDoc = DocumentFile.fromTreeUri(this, savedDirUri!!)
                    for (part in relativePath.split('/')) {
                        currentDoc = currentDoc?.findFile(part)
                    }
                    if (currentDoc != null) {
                        logger.info(
                            "native.playable_uri.resolved",
                            data = mapOf(
                                "mediaHash" to mediaHash,
                                "branch" to "saf",
                                "scheme" to "content"
                            )
                        )
                        return currentDoc.uri.toString()
                    } else {
                        logger.warning(
                            "native.playable_uri.saf_not_found",
                            data = mapOf("mediaHash" to mediaHash)
                        )
                    }
                } else {
                    logger.warning(
                        "native.playable_uri.outside_tree",
                        data = mapOf(
                            "mediaHash" to mediaHash,
                            "rootResolved" to (rootPath != null)
                        )
                    )
                }
            } catch (e: Exception) {
                logger.error(
                    "native.playable_uri.saf_failed",
                    error = e,
                    data = mapOf("mediaHash" to mediaHash)
                )
            }
        }
        logger.info(
            "native.playable_uri.fallback",
            data = mapOf("mediaHash" to mediaHash, "branch" to "file_path")
        )
        return path
    }

    private fun readEntryJsonNative(path: String?): String? {
        val logger = DiagnosticLogger
        if (path.isNullOrEmpty()) {
            logger.warning("native.entry_json.empty_path")
            return null
        }
        return readEntryJsonViaSAF(path) ?: run {
            try {
                val file = File(path)
                if (file.exists() && file.canRead()) {
                    logger.debug(
                        "native.entry_json.file_read",
                        data = mapOf("fileHash" to logger.pathHash(path))
                    )
                    file.readText()
                } else {
                    logger.warning(
                        "native.entry_json.file_unavailable",
                        data = mapOf("fileHash" to logger.pathHash(path))
                    )
                    null
                }
            } catch (e: Exception) {
                logger.warning(
                    "native.entry_json.file_failed",
                    error = e,
                    data = mapOf("fileHash" to logger.pathHash(path))
                )
                null
            }
        }
    }

    private fun openDirectoryPicker() {
        DiagnosticLogger.info("native.directory_picker.open")
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        intent.addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            intent.putExtra(
                DocumentsContract.EXTRA_INITIAL_URI,
                Uri.parse(
                    "content://com.android.externalstorage.documents/document/primary%3AAndroid%2Fdata"
                )
            )
        }
        startActivityForResult(intent, PICK_DIR_REQUEST_CODE)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK_DIR_REQUEST_CODE) return
        val uri = data?.data
        if (resultCode == RESULT_OK && uri != null) {
            savedDirUri = uri
            val persistedFlags = (data.flags and
                (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION))
                .let { flags ->
                    if ((flags and Intent.FLAG_GRANT_READ_URI_PERMISSION) != 0) {
                        flags
                    } else {
                        Intent.FLAG_GRANT_READ_URI_PERMISSION
                    }
                }
            try {
                contentResolver.takePersistableUriPermission(uri, persistedFlags)
                DiagnosticLogger.info("native.directory_picker.permission_persisted")
            } catch (e: Exception) {
                DiagnosticLogger.warning(
                    "native.directory_picker.permission_persist_failed",
                    error = e
                )
            }
            val useSaf = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
            val selectedValue = if (useSaf) uri.toString() else resolveRealPath(uri)
            DiagnosticLogger.info(
                "native.directory_picker.selected",
                data = mapOf(
                    "accessMode" to if (useSaf) "saf" else "legacy_file",
                    "resolved" to (selectedValue != null)
                )
            )
            resultCallback?.success(selectedValue)
            resultCallback = null
        } else {
            DiagnosticLogger.info(
                "native.directory_picker.cancelled",
                data = mapOf("requestCode" to requestCode)
            )
            resultCallback?.success(null)
            resultCallback = null
        }
    }

    private fun restorePersistedDirectoryUri() {
        savedDirUri = contentResolver.persistedUriPermissions
            .asSequence()
            .filter { it.isReadPermission && it.uri.toString().contains("/tree/") }
            .maxByOrNull { it.persistedTime }
            ?.uri
        if (savedDirUri != null) {
            DiagnosticLogger.info("native.directory_picker.restored")
        }
    }

    private fun hasPersistedTreePermission(uri: Uri): Boolean {
        val value = uri.toString()
        return contentResolver.persistedUriPermissions.any { permission ->
            permission.isReadPermission && value.startsWith(permission.uri.toString())
        }
    }

    private fun resolveRealPath(uri: Uri?): String? {
        if (uri == null) {
            DiagnosticLogger.warning("native.path_resolve.null_uri")
            return null
        }
        val uriPath = uri.path
        if (uriPath == null) {
            DiagnosticLogger.warning("native.path_resolve.no_uri_path")
            return null
        }
        
        if (uriPath.contains("MuMuShared")) {
            val parts = uriPath.split(":")
            if (parts.size > 1) {
                val subPath = parts[1].replace("/tree/", "").replace("/document/", "")
                val resolved = File(Environment.getExternalStorageDirectory(), subPath).absolutePath
                DiagnosticLogger.info(
                    "native.path_resolve.mumu",
                    data = mapOf("rootHash" to DiagnosticLogger.pathHash(resolved))
                )
                return resolved
            }
            DiagnosticLogger.warning("native.path_resolve.mumu_malformed")
        }
        
        if (uriPath.startsWith("/tree/primary:")) {
            val subPath = uriPath.replace("/tree/primary:", "")
            val resolved = File(Environment.getExternalStorageDirectory(), subPath).absolutePath
            DiagnosticLogger.info(
                "native.path_resolve.primary",
                data = mapOf("rootHash" to DiagnosticLogger.pathHash(resolved))
            )
            return resolved
        }
        
        DiagnosticLogger.warning(
            "native.path_resolve.fallback_external_root",
            data = mapOf("uriPathHash" to DiagnosticLogger.pathHash(uriPath))
        )
        return Environment.getExternalStorageDirectory().absolutePath
    }
}
