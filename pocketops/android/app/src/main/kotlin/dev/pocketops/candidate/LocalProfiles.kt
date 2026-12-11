package dev.pocketops.candidate

import android.app.Activity
import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.Intent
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
import java.nio.ByteBuffer
import java.util.concurrent.Executors

internal class LocalProfiles(private val activity: MainActivity) {
    private val file = AtomicFile(File(activity.noBackupFilesDir, "profiles-v1.json"))
    private val documentsWorker = Executors.newSingleThreadExecutor()
    private var picker: MethodChannel.Result? = null
    private var exportBytes: ByteArray? = null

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
        if (picker != null) throw IOException()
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
        if (request != IMPORT_DOCUMENT && request != EXPORT_DOCUMENT) return false
        val callback = picker ?: return true
        val bytes = exportBytes
        exportBytes = null
        val uri = data?.data
        if (code != Activity.RESULT_OK || uri == null) {
            picker = null
            callback.success(null)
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
                val buffer = ByteArray(MAX_IMPORT + 1)
                try {
                    input.use {
                        var size = 0
                        while (size < buffer.size) {
                            val count = it.read(buffer, size, buffer.size - size)
                            if (count < 0) break
                            if (count == 0) throw IOException()
                            size += count
                        }
                        if (size > MAX_IMPORT) throw IOException()
                        buffer.copyOf(size)
                    }
                } finally {
                    buffer.fill(0)
                }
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

    fun close() {
        picker?.success(null)
        picker = null
        exportBytes = null
        documentsWorker.shutdownNow()
    }

    private companion object {
        const val IMPORT_DOCUMENT = 7293
        const val EXPORT_DOCUMENT = 7294
        const val MAX_IMPORT = 256 * 1024
        const val MAX_STATE = 2 * 1024 * 1024
    }
}
