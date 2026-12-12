package dev.pocketops.candidate

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.system.Os
import android.system.OsConstants
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Owns private staging and the SAF document. Remote paths never reach Android. */
internal class DownloadDocuments(private val activity: MainActivity) {
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val cancelled = AtomicBoolean(false)
    private var picker: MethodChannel.Result? = null
    private var token: String? = null
    private val ownership = Any()
    private var nextRequest = PICK_REQUESTS.first
    private var pendingRequest: Int? = null

    fun saveState(state: Bundle) {
        state.putInt(NEXT_REQUEST, nextRequest)
    }

    fun restoreState(state: Bundle) {
        nextRequest = state.getInt(NEXT_REQUEST, PICK_REQUESTS.first)
    }

    private val tokenPattern = Regex("[a-f0-9]{32}")
    private var pickerDeadline = 0L
    private val pickerTimeout = Runnable {
        val callback = picker ?: return@Runnable
        fail(callback, "picker_timeout", "选择目录超时")
        activity.endSystemDialogGrace()
    }
    val showingPicker: Boolean get() = picker != null
    private var tree: Uri? = null
    private var stage: File? = null
    private var output: FileOutputStream? = null
    private var expected = 0L
    private var written = 0L
    private var appending = false
    private var publishing = false

    private data class Publication(val status: String, val name: String? = null)

    init {
        // An earlier Activity can still have a worker in system I/O. Its
        // staging file must survive until that worker has actually returned.
        if (activeOwner == null) {
            activity.cacheDir.listFiles { _, name ->
                name.startsWith("pocketops-download-") && name.endsWith(".partial")
            }?.forEach { it.delete() }
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            val owner = call.argument<String>("token")
            if (owner == null || !tokenPattern.matches(owner)) throw IllegalStateException()
            if (call.method != "choose" && owner != token) {
                if (call.method == "abort") result.success(null)
                else result.error("cancelled", "下载请求已过期", null)
                return
            }
            when (call.method) {
                "choose" -> {
                    if (activeOwner != null || nextRequest !in PICK_REQUESTS ||
                        !activity.isResumedForLocalOperations
                    ) {
                        result.error("busy", "下载正在进行", null)
                        return
                    }
                    activeOwner = ownership
                    token = owner
                    picker = result
                    val request = nextRequest++
                    pendingRequest = request
                    pickerDeadline = SystemClock.elapsedRealtime() + PICKER_TIMEOUT_MS
                    main.postDelayed(pickerTimeout, PICKER_TIMEOUT_MS)
                    activity.startActivityForResult(
                        Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).putExtra(Intent.EXTRA_LOCAL_ONLY, true).addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        ),
                        request
                    )
                }
                "start" -> {
                    if (!activity.isResumedForLocalOperations) throw IllegalStateException()
                    val size = call.argument<Number>("size")?.toLong()
                    if (tree == null || stage != null || publishing || size == null || size !in 0..MAX_BYTES) {
                        throw IllegalStateException("invalid download state")
                    }
                    if (activity.cacheDir.usableSpace < size + 8L * 1024 * 1024) {
                        result.error("space", "缓存空间不足", null)
                        return
                    }
                    cancelled.set(false)
                    expected = size
                    written = 0
                    val file = File.createTempFile("pocketops-download-", ".partial", activity.cacheDir)
                    stage = file
                    output = FileOutputStream(file)
                    result.success(null)
                }
                "append" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null || bytes.isEmpty() || bytes.size > CHUNK_SIZE ||
                        stage == null || appending || publishing || cancelled.get() || written + bytes.size > expected
                    ) throw IllegalStateException("invalid chunk")
                    val stream = checkNotNull(output)
                    appending = true
                    executor.execute {
                        val saved = try {
                            checkCancelled()
                            stream.write(bytes)
                            true
                        } catch (_: IOException) {
                            false
                        }
                        main.post {
                            appending = false
                            when {
                                cancelled.get() -> fail(result, "cancelled", "下载已取消")
                                !saved -> fail(result, "failed", "无法写入下载暂存文件")
                                else -> {
                                    written += bytes.size
                                    result.success(null)
                                }
                            }
                        }
                    }
                }
                "publish" -> {
                    val name = call.argument<String>("name")
                    if (!activity.isResumedForLocalOperations ||
                        stage == null || tree == null || appending || publishing || name == null || written != expected) {
                        throw IllegalStateException("invalid publication state")
                    }
                    val stream = checkNotNull(output)
                    output = null
                    publishing = true
                    val selectedTree = tree!!
                    val staged = stage!!
                    val total = expected
                    executor.execute {
                        val status = try {
                            stream.use {
                                checkCancelled()
                                it.fd.sync()
                            }
                            publish(selectedTree, staged, safeName(name), total)
                        } catch (_: IOException) {
                            Publication(if (cancelled.get()) "cancelled" else "failed")
                        } finally {
                            staged.delete()
                        }
                        main.post {
                            stage = null
                            tree = null
                            token = null
                            publishing = false
                            releaseOwnership()
                            result.success(mapOf("status" to status.status, "name" to status.name))
                        }
                    }
                }
                "abort" -> {
                    suspendOperation()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (_: SecurityException) {
            fail(result, "permission", "目录权限不足")
        } catch (_: IOException) {
            fail(result, "failed", "本地下载操作失败")
        } catch (_: IllegalStateException) {
            fail(result, "failed", "本地下载操作失败")
        } catch (_: android.content.ActivityNotFoundException) {
            fail(result, "failed", "系统文件选择器不可用")
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode !in PICK_REQUESTS) return false
        if (requestCode != pendingRequest) return true
        pendingRequest = null
        val callback = picker ?: return true
        val owner = token
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            suspendOperation()
            return true
        }
        // This provider creates a distinct child when a name already exists.
        if (uri.scheme != ContentResolver.SCHEME_CONTENT ||
            uri.authority != "com.android.externalstorage.documents" ||
            !DocumentsContract.isTreeUri(uri)
        ) {
            fail(callback, "provider", "请选择设备本地存储目录")
            return true
        }
        activity.whenResumed {
            if (owner == token && picker === callback) {
                if (SystemClock.elapsedRealtime() >= pickerDeadline) {
                    pickerTimeout.run()
                    return@whenResumed
                }
                main.removeCallbacks(pickerTimeout)
                picker = null
                tree = uri
                callback.success(true)
            }
        }
        return true
    }

    private fun fail(result: MethodChannel.Result, code: String, message: String) {
        if (picker === result) picker = null
        suspendOperation()
        result.error(code, message, null)
    }

    fun suspendOperation() {
        cancelled.set(true)
        main.removeCallbacks(pickerTimeout)
        pendingRequest = null
        picker?.success(false)
        picker = null
        if (!appending && !publishing) {
            try {
                clearStage()
            } catch (_: IOException) {
                // A failed close cannot publish the private staging file.
            }
        }
    }

    fun close() {
        suspendOperation()
        executor.shutdown()
    }

    private fun publish(treeUri: Uri, file: File, name: String, size: Long): Publication {
        var publicationStarted = false
        var createdName: String? = null
        return try {
            val resolver = activity.contentResolver
            if (!activity.isSystemDocumentProvider("com.android.externalstorage.documents")) {
                throw SecurityException()
            }
            val treeId = DocumentsContract.getTreeDocumentId(treeUri)
            val parent = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeId)
            val flags = resolver.query(parent, arrayOf(Document.COLUMN_FLAGS), null, null, null)?.use {
                if (!it.moveToFirst()) throw IOException()
                it.getInt(0)
            } ?: throw IOException()
            if (flags and Document.FLAG_DIR_SUPPORTS_CREATE == 0) throw SecurityException()
            val expectedDigest = digestFile(file, size)
            checkCancelled()
            // From this point a failure may leave a partial, newly created document.
            publicationStarted = true
            val created = DocumentsContract.createDocument(
                resolver, parent, "application/octet-stream", name
            ) ?: throw IOException()
            checkCancelled()
            if (created.scheme != treeUri.scheme || created.authority != treeUri.authority) throw IOException()
            val id = DocumentsContract.getDocumentId(created)
            val prefix = if (treeId.endsWith(':')) treeId else "$treeId/"
            if (!id.startsWith(prefix) || id.length == prefix.length || '/' in id.substring(prefix.length)) {
                throw IOException()
            }
            createdName = id.substring(prefix.length)
            val uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, id)
            val identity = resolver.openFileDescriptor(uri, "wa")?.let { descriptor ->
                ParcelFileDescriptor.AutoCloseOutputStream(descriptor).use { dest ->
                    val stat = Os.fstat(dest.fd)
                    if (!OsConstants.S_ISREG(stat.st_mode) || stat.st_size != 0L ||
                        Os.fcntlInt(dest.fd, OsConstants.F_GETFL, 0) and OsConstants.O_APPEND == 0
                    ) throw IOException()
                    file.inputStream().use { source ->
                        val buffer = ByteArray(CHUNK_SIZE)
                        while (true) {
                            checkCancelled()
                            val count = source.read(buffer)
                            if (count < 0) break
                            dest.write(buffer, 0, count)
                        }
                    }
                    dest.flush()
                    dest.fd.sync()
                    stat.st_dev to stat.st_ino
                }
            } ?: throw IOException()
            val digest = MessageDigest.getInstance("SHA-256")
            var read = 0L
            resolver.openFileDescriptor(uri, "r")?.let { descriptor ->
                ParcelFileDescriptor.AutoCloseInputStream(descriptor).use { input ->
                    val stat = Os.fstat(input.fd)
                    if (!OsConstants.S_ISREG(stat.st_mode) ||
                        (stat.st_dev to stat.st_ino) != identity || stat.st_size != size
                    ) throw IOException()
                    val buffer = ByteArray(CHUNK_SIZE)
                    while (true) {
                        checkCancelled()
                        val count = input.read(buffer)
                        if (count < 0) break
                        read += count
                        if (read > size) throw IOException()
                        digest.update(buffer, 0, count)
                    }
                }
            } ?: throw IOException()
            if (read != size || !MessageDigest.isEqual(expectedDigest, digest.digest())) throw IOException()
            Publication("verified", createdName)
        } catch (_: SecurityException) {
            if (publicationStarted) Publication("unknown", createdName) else Publication("permission")
        } catch (_: IOException) {
            if (publicationStarted) Publication("unknown", createdName)
            else Publication(if (cancelled.get()) "cancelled" else "failed")
        } catch (_: android.system.ErrnoException) {
            if (publicationStarted) Publication("unknown", createdName) else Publication("failed")
        } catch (_: android.os.OperationCanceledException) {
            if (publicationStarted) Publication("unknown", createdName) else Publication("cancelled")
        } catch (_: UnsupportedOperationException) {
            if (publicationStarted) Publication("unknown", createdName) else Publication("failed")
        } catch (_: android.database.SQLException) {
            if (publicationStarted) Publication("unknown", createdName) else Publication("failed")
        } catch (_: IllegalArgumentException) {
            if (publicationStarted) Publication("unknown", createdName) else Publication("failed")
        } catch (_: IllegalStateException) {
            // ExternalStorageProvider can throw this when exclusive creation
            // loses a name race. Treat outcomes after creation as unknown.
            if (publicationStarted) Publication("unknown", createdName) else Publication("failed")
        }
    }

    private fun digestFile(file: File, size: Long): ByteArray {
        val digest = MessageDigest.getInstance("SHA-256")
        var count = 0L
        file.inputStream().use { input ->
            val buffer = ByteArray(CHUNK_SIZE)
            while (true) {
                checkCancelled()
                val read = input.read(buffer)
                if (read < 0) break
                count += read
                if (count > size) throw IOException()
                digest.update(buffer, 0, read)
            }
        }
        if (count != size) throw IOException()
        return digest.digest()
    }

    private fun checkCancelled() {
        if (cancelled.get()) throw IOException("cancelled")
    }

    private fun clearStage() {
        try {
            output?.close()
        } finally {
            output = null
            stage?.delete()
            stage = null
            tree = null
            token = null
            releaseOwnership()
        }
    }

    private fun releaseOwnership() {
        if (activeOwner === ownership) activeOwner = null
    }

    private fun safeName(name: String): String {
        val value = name.codePoints().limit(60).toArray().fold(StringBuilder()) { out, cp ->
            if (Character.isISOControl(cp) || Character.getType(cp) == Character.FORMAT.toInt() ||
                cp <= Char.MAX_VALUE.code && cp.toChar() in "\\/:*?\"<>|"
            ) out.append('_') else out.appendCodePoint(cp)
        }.toString().trim().trim('.')
        return value.ifBlank { "PocketOps-download" }
    }

    private companion object {
        // Main thread only. Hold the slot across recreation without retaining an Activity.
        var activeOwner: Any? = null
        val PICK_REQUESTS = 0x1000..0x1fff
        const val NEXT_REQUEST = "pocketops.download.nextRequest"
        const val PICKER_TIMEOUT_MS = 45_000L
        const val CHUNK_SIZE = 32 * 1024
        const val MAX_BYTES = 32L * 1024 * 1024
    }
}
