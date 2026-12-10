package dev.pocketops.candidate

import android.app.Activity
import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.ParcelFileDescriptor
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
                "androidApi" -> result.success(android.os.Build.VERSION.SDK_INT)
                "secureScreenLock" -> result.success(activity.getSystemService(KeyguardManager::class.java)?.isDeviceSecure)
                "chooseImport" -> {
                    chooseDocument(result, Intent(Intent.ACTION_OPEN_DOCUMENT), IMPORT_DOCUMENT)
                }
                "exportProfiles" -> {
                    val bytes = call.arguments<ByteArray>() ?: throw IOException()
                    if (bytes.isEmpty() || bytes.size > MAX_IMPORT) throw IOException()
                    chooseDocument(result, Intent(Intent.ACTION_CREATE_DOCUMENT)
                        .putExtra(Intent.EXTRA_TITLE, "PocketOps-profiles.json"), EXPORT_DOCUMENT, bytes)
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
            activity.startActivityForResult(intent.addCategory(Intent.CATEGORY_OPENABLE)
                .setType("application/json"), request)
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
            if (bytes == null || uri.scheme != "content" || uri.authority != "com.android.externalstorage.documents") {
                picker = null
                callback.error("export_provider", null, null)
                return true
            }
            documentsWorker.execute {
                val verified = try {
                    val resolver = activity.contentResolver
                    val descriptor = resolver.openFileDescriptor(uri, "wa") ?: throw IOException()
                    ParcelFileDescriptor.AutoCloseOutputStream(descriptor).use { output ->
                        val stat = Os.fstat(output.fd)
                        if (!OsConstants.S_ISREG(stat.st_mode) || stat.st_size != 0L ||
                            Os.fcntlInt(output.fd, OsConstants.F_GETFL, 0) and OsConstants.O_APPEND == 0
                        ) throw IOException()
                        output.write(bytes)
                        output.fd.sync()
                    }
                    val input = resolver.openInputStream(uri) ?: throw IOException()
                    input.buffered().use { source ->
                        bytes.all { source.read() == (it.toInt() and 0xff) } && source.read() == -1
                    }
                } catch (_: IOException) {
                    false
                } catch (_: SecurityException) {
                    false
                } catch (_: ErrnoException) {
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
