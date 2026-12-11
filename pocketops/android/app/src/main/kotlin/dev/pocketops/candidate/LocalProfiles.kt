package dev.pocketops.candidate

import android.app.Activity
import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.util.AtomicFile
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors

internal class LocalProfiles(private val activity: MainActivity) {
    private val file = AtomicFile(File(activity.noBackupFilesDir, "profiles-v1.json"))
    private val documentsWorker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var picker: MethodChannel.Result? = null
    private var exportBytes: ByteArray? = null
    private var privateKeyReadInProgress = false
    private val privateKeyTimeout = Runnable {
        val callback = picker
        picker = null
        callback?.error("private_key_timeout", null, null)
    }

    private class DocumentTooLarge : IOException()

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "load" -> {
                    val bytes = try {
                        file.readFully()
                    } catch (error: FileNotFoundException) {
                        if (file.baseFile.exists()) throw error
                        null
                    }
                    if (bytes != null && bytes.size > MAX_STATE) throw IOException()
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
                        file.readFully().contentEquals(value)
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
                "chooseImport" -> {
                    chooseDocument(result, Intent(Intent.ACTION_OPEN_DOCUMENT), IMPORT_DOCUMENT)
                }
                "choosePrivateKey" -> {
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("*/*")
                        .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    chooseDocument(result, intent, IMPORT_PRIVATE_KEY)
                }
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

    private fun chooseDocument(result: MethodChannel.Result, intent: Intent, request: Int, bytes: ByteArray? = null) {
        if (picker != null || privateKeyReadInProgress) throw IOException()
        try {
            if (request == IMPORT_DOCUMENT) {
                intent.addCategory(Intent.CATEGORY_OPENABLE).setType("application/json")
            }
            activity.startActivityForResult(intent, request)
        } catch (error: ActivityNotFoundException) {
            throw IOException(error)
        }
        picker = result
        exportBytes = bytes
    }

    fun onActivityResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != IMPORT_DOCUMENT && request != EXPORT_DOCUMENT && request != IMPORT_PRIVATE_KEY) return false
        val callback = picker ?: return true
        val bytes = exportBytes
        exportBytes = null
        val uri = data?.data
        if (code != Activity.RESULT_OK || uri == null) {
            picker = null
            callback.success(null)
            return true
        }
        if (request == IMPORT_PRIVATE_KEY) {
            activity.whenResumed { if (picker === callback) readPrivateKey(uri, callback) }
            return true
        }
        if (request == EXPORT_DOCUMENT) {
            if (bytes == null || uri.scheme != "content" ||
                uri.authority != "com.android.externalstorage.documents" || !DocumentsContract.isTreeUri(uri)) {
                picker = null
                callback.error("export_provider", null, null)
                return true
            }
            documentsWorker.execute {
                val verified = try {
                    val resolver = activity.contentResolver
                    val treeId = DocumentsContract.getTreeDocumentId(uri)
                    val parent = DocumentsContract.buildDocumentUriUsingTree(uri, treeId)
                    val flags = resolver.query(parent, arrayOf(Document.COLUMN_FLAGS), null, null, null)?.use {
                        if (!it.moveToFirst()) throw IOException()
                        it.getInt(0)
                    } ?: throw IOException()
                    if (flags and Document.FLAG_DIR_SUPPORTS_CREATE == 0) throw IOException()
                    // ExternalStorageProvider creates a separate child for a name collision.
                    val created = DocumentsContract.createDocument(
                        resolver, parent, "application/json", "PocketOps-profiles.json"
                    ) ?: throw IOException()
                    if (created.authority != uri.authority) throw IOException()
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
                        output.write(bytes)
                        output.fd.sync()
                    }
                    val input = resolver.openInputStream(document) ?: throw IOException()
                    input.buffered().use { source ->
                        bytes.all { source.read() == (it.toInt() and 0xff) } && source.read() == -1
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
                activity.runOnUiThread {
                    if (picker === callback) {
                        picker = null
                        if (verified) callback.success(true) else callback.error("export_unknown", null, null)
                    }
                }
            }
            return true
        }
        documentsWorker.execute {
            val payload = try {
                val input = activity.contentResolver.openInputStream(uri) ?: throw IOException()
                input.use { readBounded(it, MAX_IMPORT) }
            } catch (_: IOException) {
                null
            } catch (_: SecurityException) {
                null
            }
            activity.runOnUiThread {
                try {
                    if (picker === callback) {
                        picker = null
                        if (payload == null) callback.error("invalid_import", null, null)
                        else callback.success(payload)
                    }
                } finally {
                    payload?.fill(0)
                }
            }
        }
        return true
    }

    private fun readPrivateKey(uri: Uri, callback: MethodChannel.Result) {
        privateKeyReadInProgress = true
        main.postDelayed(privateKeyTimeout, PRIVATE_KEY_TIMEOUT_MS)
        documentsWorker.execute {
            var payload: ByteArray? = null
            val error = try {
                if (uri.scheme != ContentResolver.SCHEME_CONTENT ||
                    !DocumentsContract.isDocumentUri(activity, uri)
                ) throw IOException()
                val descriptor = activity.contentResolver.openFileDescriptor(uri, "r") ?: throw IOException()
                ParcelFileDescriptor.AutoCloseInputStream(descriptor).use { input ->
                    val stat = Os.fstat(descriptor.fileDescriptor)
                    if (!OsConstants.S_ISREG(stat.st_mode)) throw IOException()
                    if (stat.st_size !in 1L..MAX_PRIVATE_KEY.toLong()) throw DocumentTooLarge()
                    val bytes = readBounded(input, MAX_PRIVATE_KEY)
                    if (bytes.isEmpty()) throw DocumentTooLarge()
                    payload = bytes
                }
                null
            } catch (_: DocumentTooLarge) {
                "private_key_size"
            } catch (_: IOException) {
                "private_key_read"
            } catch (_: SecurityException) {
                "private_key_read"
            } catch (_: ErrnoException) {
                "private_key_read"
            } catch (_: IllegalArgumentException) {
                "private_key_read"
            }
            main.post {
                try {
                    privateKeyReadInProgress = false
                    main.removeCallbacks(privateKeyTimeout)
                    if (picker === callback) {
                        picker = null
                        if (error == null) callback.success(payload) else callback.error(error, null, null)
                    }
                } finally {
                    payload?.fill(0)
                }
            }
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

    fun suspendPrivateKeyRead() {
        if (!privateKeyReadInProgress) return
        main.removeCallbacks(privateKeyTimeout)
        val callback = picker
        picker = null
        callback?.success(null)
    }

    fun close() {
        main.removeCallbacks(privateKeyTimeout)
        picker?.success(null)
        picker = null
        exportBytes = null
        documentsWorker.shutdownNow()
    }

    private companion object {
        const val IMPORT_DOCUMENT = 7293
        const val EXPORT_DOCUMENT = 7294
        const val IMPORT_PRIVATE_KEY = 7295
        const val MAX_IMPORT = 256 * 1024
        const val MAX_PRIVATE_KEY = 64 * 1024
        const val PRIVATE_KEY_TIMEOUT_MS = 30_000L
        const val MAX_STATE = 2 * 1024 * 1024
    }
}
