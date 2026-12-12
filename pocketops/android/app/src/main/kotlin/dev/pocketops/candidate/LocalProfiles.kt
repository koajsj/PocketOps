package dev.pocketops.candidate

import android.app.Activity
import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.PersistableBundle
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.util.AtomicFile
import android.util.JsonReader
import android.util.JsonToken
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.io.StringReader
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

internal class LocalProfiles(private val activity: MainActivity) {
    private val file = AtomicFile(File(activity.noBackupFilesDir, "profiles-v1.json"))
    private val documentsWorker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private data class Picker(
        val request: Int,
        val result: MethodChannel.Result,
        val exportBytes: ByteArray?,
        val cancelled: AtomicBoolean = AtomicBoolean(false),
    )

    private var picker: Picker? = null
    private var exportTimeout: Runnable? = null
    private var reading = false
    private val readTimeout = Runnable {
        val pending = picker
        picker = null
        if (pending != null) {
            pending.cancelled.set(true)
            pending.result.error(
                if (pending.request == IMPORT_PRIVATE_KEY) "private_key_timeout" else "import_timeout",
                null, null,
            )
        }
    }

    private class DocumentTooLarge : IOException()

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "load" -> {
                    val bytes = try {
                        file.readBounded(MAX_STATE)
                    } catch (error: FileNotFoundException) {
                        if (file.baseFile.exists()) throw error
                        null
                    }
                    val content = bytes?.let {
                        Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(it)).toString()
                    }
                    result.success(content)
                }
                "save" -> {
                    val value = call.arguments<String>()?.toByteArray(Charsets.UTF_8) ?: throw IOException()
                    if (value.size > MAX_STATE) throw IOException()
                    val stream = file.startWrite()
                    try {
                        stream.write(value)
                        stream.fd.sync()
                        file.finishWrite(stream)
                    } catch (error: IOException) {
                        file.failWrite(stream)
                        throw error
                    }
                    val verified = try {
                        file.readBounded(MAX_STATE).contentEquals(value)
                    } catch (_: IOException) {
                        false
                    } catch (_: SecurityException) {
                        false
                    }
                    if (verified) result.success(null)
                    else result.error("storage_unconfirmed", null, null)
                }
                "diagnostics" -> {
                    val app = activity.packageManager.getPackageInfo(activity.packageName, 0)
                    result.success(mapOf(
                        "androidApi" to android.os.Build.VERSION.SDK_INT,
                        "secureScreenLock" to activity.getSystemService(KeyguardManager::class.java)?.isDeviceSecure,
                        "appVersion" to "${app.versionName}+${app.longVersionCode}",
                    ))
                }
                "copyTerminalSelection" -> {
                    val text = call.arguments<String>() ?: throw IOException()
                    if (!activity.isResumedForLocalOperations || text.isEmpty() || text.length > MAX_CLIPBOARD) {
                        result.error("terminal_clipboard", null, null)
                    } else {
                        val clip = ClipData.newPlainText("PocketOps", text)
                        clip.description.extras = PersistableBundle().apply {
                            putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                        }
                        val clipboard = activity.getSystemService(ClipboardManager::class.java) ?: throw IOException()
                        clipboard.setPrimaryClip(clip)
                        result.success(null)
                    }
                }
                "chooseImport" -> chooseInput(result, IMPORT_DOCUMENT, "application/json")
                "choosePrivateKey" -> chooseInput(result, IMPORT_PRIVATE_KEY, "*/*")
                "exportProfiles" -> {
                    val bytes = call.arguments<ByteArray>() ?: throw IOException()
                    if (bytes.isEmpty() || bytes.size > MAX_IMPORT) throw IOException()
                    chooseDocument(result, Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), EXPORT_DOCUMENT, bytes)
                }
                else -> result.notImplemented()
            }
        } catch (_: IOException) {
            result.error("local_storage", null, null)
        } catch (_: SecurityException) {
            result.error("local_storage", null, null)
        }
    }

    private fun chooseInput(result: MethodChannel.Result, request: Int, mime: String) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(mime)
            .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        chooseDocument(result, intent, request)
    }

    private fun chooseDocument(result: MethodChannel.Result, intent: Intent, request: Int, bytes: ByteArray? = null) {
        if (ProfileExport.busy) {
            result.error("export_busy", null, null)
            return
        }
        if (picker != null || reading || !activity.isResumedForLocalOperations) throw IOException()
        try {
            activity.startActivityForResult(intent, request)
        } catch (error: ActivityNotFoundException) {
            throw IOException(error)
        }
        picker = Picker(request, result, bytes)
    }

    fun onActivityResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != IMPORT_DOCUMENT && request != EXPORT_DOCUMENT && request != IMPORT_PRIVATE_KEY) return false
        val pending = picker ?: return true
        if (request != pending.request) return true
        val callback = pending.result
        val uri = data?.data
        if (code != Activity.RESULT_OK || uri == null) {
            picker = null
            callback.success(null)
            return true
        }
        if (request == EXPORT_DOCUMENT) {
            val bytes = pending.exportBytes
            if (bytes == null || uri.scheme != "content" ||
                uri.authority != EXTERNAL_STORAGE || !DocumentsContract.isTreeUri(uri)) {
                picker = null
                callback.error("export_provider", null, null)
                return true
            }
            picker = null
            exportDocument(uri, bytes, callback)
            return true
        }
        activity.whenResumed { if (picker === pending) readDocument(uri, pending) }
        return true
    }

    private fun exportDocument(uri: Uri, bytes: ByteArray, callback: MethodChannel.Result) {
        val operation = ProfileExport.start()
        if (operation == null) {
            callback.error("export_busy", null, null)
            return
        }
        fun reply(result: ProfileExport.Result?) {
            if (result == null) return
            exportTimeout?.let { main.removeCallbacks(it) }
            exportTimeout = null
            when (result) {
                ProfileExport.Result.VERIFIED -> callback.success(true)
                ProfileExport.Result.NOT_CREATED -> callback.error("export_not_created", null, null)
                ProfileExport.Result.UNKNOWN -> callback.error("export_unknown", null, null)
            }
        }
        val timeout = Runnable { reply(operation.finish()) }
        exportTimeout = timeout
        main.postDelayed(timeout, DOCUMENT_TIMEOUT_MS)
        documentsWorker.execute {
            var verified = false
            try {
                verified = writeAndVerify(uri, bytes, operation)
            } finally {
                main.post { reply(operation.workerReturned(verified)) }
            }
        }
    }

    private fun writeAndVerify(uri: Uri, bytes: ByteArray, operation: ProfileExport): Boolean {
        return try {
            val resolver = activity.contentResolver
            if (!activity.isSystemDocumentProvider(EXTERNAL_STORAGE)) throw IOException()
            val treeId = DocumentsContract.getTreeDocumentId(uri)
            val parent = DocumentsContract.buildDocumentUriUsingTree(uri, treeId)
            val flags = resolver.query(parent, arrayOf(Document.COLUMN_FLAGS), null, null, null)?.use {
                if (!it.moveToFirst()) throw IOException()
                it.getInt(0)
            } ?: throw IOException()
            if (flags and Document.FLAG_DIR_SUPPORTS_CREATE == 0) throw IOException()
            if (!operation.beginCreation()) return false
            // ExternalStorageProvider creates a separate child for a name collision.
            val created = DocumentsContract.createDocument(
                resolver, parent, "application/json", "PocketOps-profiles.json"
            ) ?: throw IOException()
            if (operation.finished || created.authority != uri.authority) throw IOException()
            val id = DocumentsContract.getDocumentId(created)
            val prefix = if (treeId.endsWith(':')) treeId else "$treeId/"
            if (!id.startsWith(prefix) || id.length == prefix.length || '/' in id.substring(prefix.length)) {
                throw IOException()
            }
            val document = DocumentsContract.buildDocumentUriUsingTree(uri, id)
            val descriptor = resolver.openFileDescriptor(document, "wa") ?: throw IOException()
            ParcelFileDescriptor.AutoCloseOutputStream(descriptor).use { output ->
                val stat = Os.fstat(output.fd)
                if (!OsConstants.S_ISREG(stat.st_mode) || stat.st_size != 0L ||
                    Os.fcntlInt(output.fd, OsConstants.F_GETFL, 0) and OsConstants.O_APPEND == 0
                ) throw IOException()
                if (operation.finished) return false
                output.write(bytes)
                output.fd.sync()
            }
            if (operation.finished) return false
            val input = resolver.openInputStream(document) ?: throw IOException()
            input.buffered().use { source ->
                bytes.all { !operation.finished && source.read() == (it.toInt() and 0xff) } &&
                    source.read() == -1
            }
        } catch (_: IOException) {
            false
        } catch (_: SecurityException) {
            false
        } catch (_: ErrnoException) {
            false
        } catch (_: IllegalArgumentException) {
            false
        } catch (_: IllegalStateException) {
            false
        }
    }

    private fun readDocument(uri: Uri, pending: Picker) {
        val privateKey = pending.request == IMPORT_PRIVATE_KEY
        val limit = if (privateKey) MAX_PRIVATE_KEY else MAX_IMPORT
        val errorCode = if (privateKey) "private_key_read" else "invalid_import"
        reading = true
        main.postDelayed(readTimeout, DOCUMENT_TIMEOUT_MS)
        documentsWorker.execute {
            var payload: ByteArray? = null
            val error = try {
                val authority = uri.authority
                if (uri.scheme != ContentResolver.SCHEME_CONTENT || authority == null ||
                    !DocumentsContract.isDocumentUri(activity, uri)
                ) throw IOException()
                if (pending.cancelled.get() || authority !in LOCAL_PROVIDERS ||
                    !activity.isSystemDocumentProvider(authority)
                ) {
                    throw IOException()
                }
                val descriptor = activity.contentResolver.openFileDescriptor(uri, "r") ?: throw IOException()
                ParcelFileDescriptor.AutoCloseInputStream(descriptor).use { input ->
                    if (pending.cancelled.get()) throw IOException()
                    val stat = Os.fstat(descriptor.fileDescriptor)
                    if (!OsConstants.S_ISREG(stat.st_mode)) throw IOException()
                    if (stat.st_size !in 1L..limit.toLong()) throw DocumentTooLarge()
                    val bytes = readBounded(input, limit)
                    payload = bytes
                    if (bytes.isEmpty()) throw DocumentTooLarge()
                    if (pending.cancelled.get()) throw IOException()
                    if (!privateKey) checkImportJson(bytes)
                }
                null
            } catch (_: DocumentTooLarge) {
                if (privateKey) "private_key_size" else errorCode
            } catch (_: IOException) {
                errorCode
            } catch (_: SecurityException) {
                errorCode
            } catch (_: ErrnoException) {
                errorCode
            } catch (_: IllegalArgumentException) {
                errorCode
            } catch (_: IllegalStateException) {
                errorCode
            }
            main.post {
                try {
                    reading = false
                    main.removeCallbacks(readTimeout)
                    if (picker === pending) {
                        picker = null
                        if (error == null) pending.result.success(payload)
                        else pending.result.error(error, null, null)
                    }
                } finally {
                    payload?.fill(0)
                }
            }
        }
    }

    private fun checkImportJson(bytes: ByteArray) {
        val text = Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString()
        JsonReader(StringReader(text)).use { reader ->
            readJsonValue(reader, 0)
            if (reader.peek() != JsonToken.END_DOCUMENT) throw IOException()
        }
    }

    private fun readJsonValue(reader: JsonReader, depth: Int) {
        when (reader.peek()) {
            JsonToken.BEGIN_OBJECT -> {
                if (depth >= 3) throw IOException()
                val names = mutableSetOf<String>()
                reader.beginObject()
                while (reader.hasNext()) {
                    if (!names.add(reader.nextName())) throw IOException()
                    readJsonValue(reader, depth + 1)
                }
                reader.endObject()
            }
            JsonToken.BEGIN_ARRAY -> {
                if (depth >= 3) throw IOException()
                reader.beginArray()
                while (reader.hasNext()) readJsonValue(reader, depth + 1)
                reader.endArray()
            }
            JsonToken.STRING, JsonToken.NUMBER, JsonToken.BOOLEAN, JsonToken.NULL -> reader.skipValue()
            else -> throw IOException()
        }
    }

    private fun readBounded(input: InputStream, limit: Int): ByteArray {
        val buffer = ByteArray(limit + 1)
        try {
            var size = 0
            while (size < buffer.size) {
                val count = input.read(buffer, size, buffer.size - size)
                if (count < 0) break
                if (count == 0) throw IOException()
                size += count
            }
            if (size > limit) throw DocumentTooLarge()
            return buffer.copyOf(size)
        } finally {
            buffer.fill(0)
        }
    }

    fun suspendDocumentRead() {
        if (!reading) return
        main.removeCallbacks(readTimeout)
        val pending = picker
        picker = null
        pending?.cancelled?.set(true)
        pending?.result?.success(null)
    }

    fun close() {
        exportTimeout?.run()
        main.removeCallbacks(readTimeout)
        picker?.let {
            it.cancelled.set(true)
            it.result.success(null)
        }
        picker = null
        // A queued export must still run its finally block to release the writer.
        if (reading) documentsWorker.shutdownNow() else documentsWorker.shutdown()
    }

    private companion object {
        const val IMPORT_DOCUMENT = 7293
        const val EXPORT_DOCUMENT = 7294
        const val IMPORT_PRIVATE_KEY = 7295
        const val MAX_IMPORT = 256 * 1024
        const val MAX_PRIVATE_KEY = 64 * 1024
        const val DOCUMENT_TIMEOUT_MS = 30_000L
        const val MAX_CLIPBOARD = 64 * 1024
        const val EXTERNAL_STORAGE = "com.android.externalstorage.documents"
        val LOCAL_PROVIDERS = setOf(
            EXTERNAL_STORAGE,
            "com.android.providers.downloads.documents",
            "com.android.providers.media.documents",
        )
        const val MAX_STATE = 2 * 1024 * 1024
    }
}
