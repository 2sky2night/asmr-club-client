package com.example.asmr_club_client

import android.content.Context
import android.os.Build
import org.json.JSONObject
import java.io.BufferedWriter
import java.io.File
import java.io.FileOutputStream
import java.io.OutputStreamWriter
import java.security.MessageDigest
import java.security.SecureRandom
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * 原生日志写入器。
 *
 * Dart 与 Kotlin 各自写独立文件，导出时再合并，避免两个运行时竞争同一文件。
 * 这里只接收已经结构化的事件，调用方必须先对路径、标题等敏感字段做摘要。
 */
object DiagnosticLogger {
    private const val MAX_FILE_BYTES = 2L * 1024L * 1024L
    private const val MAX_TOTAL_BYTES = 10L * 1024L * 1024L

    private val lock = Any()
    private var initialized = false
    private var context: Context? = null
    private var logDirectory: File? = null
    private var currentFile: File? = null
    private var writer: BufferedWriter? = null
    private var currentBytes = 0L
    private var part = 0
    private var sequence = 0L
    private var salt: String = ""

    @Volatile
    private var sessionId: String = "native-uninitialized"

    fun initialize(appContext: Context) {
        synchronized(lock) {
            if (initialized) return
            context = appContext.applicationContext
            val root = File(context!!.filesDir, "diagnostics")
            val directory = File(root, "native")
            directory.mkdirs()
            logDirectory = directory
            salt = loadOrCreateSalt(File(root, "salt.txt"))
            initialized = true
            openWriter()
            cleanupOldFiles()
        }
    }

    fun setSessionId(value: String) {
        if (value.isNotEmpty()) sessionId = value
    }

    fun debug(event: String, data: Map<String, Any?> = emptyMap()) =
        log("debug", event, null, null, null, data)

    fun info(
        event: String,
        message: String? = null,
        data: Map<String, Any?> = emptyMap()
    ) = log("info", event, message, null, null, data)

    fun warning(
        event: String,
        message: String? = null,
        error: Throwable? = null,
        data: Map<String, Any?> = emptyMap()
    ) = log("warning", event, message, error, null, data)

    fun error(
        event: String,
        message: String? = null,
        error: Throwable? = null,
        data: Map<String, Any?> = emptyMap()
    ) = log("error", event, message, error, null, data)

    fun fatal(
        event: String,
        message: String? = null,
        error: Throwable? = null,
        data: Map<String, Any?> = emptyMap()
    ) = log("fatal", event, message, error, null, data)

    fun pathHash(value: String?): String? {
        if (value.isNullOrEmpty()) return null
        val digest = MessageDigest.getInstance("SHA-256")
            .digest("$salt|$value".toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }.take(16)
    }

    fun sanitize(input: String?): String? {
        if (input == null) return null
        var text = input
        text = text.replace(Regex("content://[^\\s,;)]+"), "<content-uri>")
        text = text.replace(Regex("https?://[^\\s,;)]+"), "<url>")
        text = text.replace(Regex("[A-Za-z]:\\\\[^\\s,;)]+"), "<path>")
        text = text.replace(
            Regex("/(?:storage|sdcard|data|proc|sys|dev)/[^\\s,;)]+"),
            "<path>"
        )
        return text
    }

    fun deviceInfo(): Map<String, Any> = mapOf(
        "manufacturer" to Build.MANUFACTURER,
        "model" to Build.MODEL,
        "release" to Build.VERSION.RELEASE,
        "sdkInt" to Build.VERSION.SDK_INT,
        "device" to Build.DEVICE
    )

    private fun log(
        level: String,
        event: String,
        message: String?,
        error: Throwable?,
        stackTrace: String?,
        data: Map<String, Any?>
    ) {
        synchronized(lock) {
            if (!initialized) return
            try {
                rotateIfNeeded()
                val record = JSONObject()
                    .put("ts", isoTimestamp())
                    .put("sessionId", sessionId)
                    .put("seq", ++sequence)
                    .put("level", level)
                    .put("event", event)
                if (message != null) record.put("message", sanitize(message))
                if (error != null) {
                    record.put("error", sanitize(error.toString()))
                    record.put(
                        "stack",
                        sanitize(error.stackTraceToString())
                    )
                }
                if (stackTrace != null) record.put("stack", sanitize(stackTrace))
                if (data.isNotEmpty()) {
                    record.put("data", sanitizeValue(data))
                }
                val line = record.toString()
                writer?.write(line)
                writer?.newLine()
                writer?.flush()
                currentBytes += line.toByteArray(Charsets.UTF_8).size + 1
            } catch (_: Exception) {
                // 诊断日志不能影响扫描和播放主流程。
            }
        }
    }

    private fun sanitizeValue(value: Any?): Any? {
        return when (value) {
            null, is Number, is Boolean -> value
            is String -> sanitize(value)
            is Map<*, *> -> JSONObject().also { target ->
                value.forEach { (key, item) ->
                    target.put(key.toString(), sanitizeValue(item))
                }
            }
            is Iterable<*> -> value.map { sanitizeValue(it) }
            else -> sanitize(value.toString())
        }
    }

    private fun rotateIfNeeded() {
        if (currentBytes < MAX_FILE_BYTES) return
        closeWriter()
        part += 1
        openWriter()
        cleanupOldFiles()
    }

    private fun openWriter() {
        val directory = logDirectory ?: return
        directory.mkdirs()
        val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
        val file = File(directory, "native-$stamp-$sessionId-$part.jsonl")
        currentFile = file
        currentBytes = if (file.exists()) file.length() else 0L
        writer = BufferedWriter(
            OutputStreamWriter(FileOutputStream(file, true), Charsets.UTF_8)
        )
    }

    private fun closeWriter() {
        try {
            writer?.flush()
            writer?.close()
        } catch (_: Exception) {
        } finally {
            writer = null
        }
    }

    private fun cleanupOldFiles() {
        val directory = logDirectory ?: return
        val files = directory.listFiles { file ->
            file.isFile && file.name.endsWith(".jsonl")
        }?.sortedBy { it.lastModified() }?.toMutableList() ?: return
        var total = files.sumOf { it.length() }
        for (file in files) {
            if (total <= MAX_TOTAL_BYTES) break
            if (currentFile?.absolutePath == file.absolutePath) continue
            val length = file.length()
            if (file.delete()) total -= length
        }
    }

    private fun loadOrCreateSalt(file: File): String {
        try {
            if (file.exists()) {
                val existing = file.readText().trim()
                if (existing.isNotEmpty()) return existing
            }
            file.parentFile?.mkdirs()
            val bytes = ByteArray(24)
            SecureRandom().nextBytes(bytes)
            val generated = bytes.joinToString("") { "%02x".format(it) }
            try {
                if (file.createNewFile()) {
                    file.writeText(generated)
                    return generated
                }
            } catch (_: Exception) {
            }
            val existing = file.readText().trim()
            return existing.ifEmpty { generated }
        } catch (_: Exception) {
            val bytes = ByteArray(24)
            SecureRandom().nextBytes(bytes)
            return bytes.joinToString("") { "%02x".format(it) }
        }
    }

    private fun isoTimestamp(): String {
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        format.timeZone = TimeZone.getTimeZone("UTC")
        return format.format(Date())
    }
}
