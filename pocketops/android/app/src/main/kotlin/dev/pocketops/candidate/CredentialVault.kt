package dev.pocketops.candidate

import android.app.Activity
import android.app.KeyguardManager
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.util.Base64
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.ProviderException
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class CredentialVault(private val activity: MainActivity) {
    private val directory = File(activity.noBackupFilesDir, "ssh-vault")
    private val keyguard = activity.getSystemService(KeyguardManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private val idPattern = Regex("[a-f0-9]{32}")
    private var pending: Request? = null
    private var promptOutstanding = false
    private val expire = Runnable {
        cancelPending()
        activity.endSystemDialogGrace()
    }

    val showingPrompt: Boolean
        get() = promptOutstanding && pending?.isExpired == false

    private data class Identity(val id: String, val binding: String)

    private data class Row(
        val alias: String,
        val publicKey: String?,
        val iv: ByteArray,
        val ciphertext: ByteArray,
    )

    private data class Request(
        val identity: Identity,
        val attempt: String?,
        val plaintext: ByteArray?,
        val publicKey: String?,
        val result: MethodChannel.Result,
        val deadline: Long = SystemClock.elapsedRealtime() + PROMPT_TIMEOUT_MS,
    ) {
        val isExpired: Boolean get() = SystemClock.elapsedRealtime() >= deadline
    }

    private class WriteUnconfirmed : IOException()

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        val supplied = if (call.method == "save") call.argument<ByteArray>("secret") else null
        try {
            when (call.method) {
                "hasCredential" -> result.success(row(identity(call)) != null)
                "publicKey" -> result.success(row(identity(call))?.publicKey)
                "save" -> {
                    val target = identity(call)
                    val key = call.argument<String>("publicKey")
                    if (supplied == null || supplied.isEmpty() || supplied.size > MAX_SECRET ||
                        (key != null && (key.length > 6000 ||
                            !(key.startsWith("ssh-ed25519 ") || key.startsWith("ssh-rsa ") ||
                              key.startsWith("ecdsa-sha2-nistp256 ") ||
                              key.startsWith("ecdsa-sha2-nistp384 ") ||
                              key.startsWith("ecdsa-sha2-nistp521 "))))
                    ) {
                        result.error("credential_unavailable", null, null)
                        return
                    }
                    begin(Request(target, null, supplied.copyOf(), key, result))
                }
                "openVerified" -> {
                    val target = identity(call)
                    val attempt = call.argument<String>("attempt") ?: throw IOException()
                    if (!idPattern.matches(attempt)) throw IOException()
                    if (row(target) == null) {
                        result.error("missing_credential", null, null)
                        return
                    }
                    begin(Request(target, attempt, null, null, result))
                }
                "cancel" -> {
                    if (pending?.attempt != null && pending?.attempt == call.arguments<String>()) cancelPending()
                    result.success(null)
                }
                "delete" -> {
                    if (pending != null) {
                        result.error("busy", null, null)
                        return
                    }
                    val id = credentialId(call)
                    val stored = file(id)
                    stored.delete()
                    if (stored.baseFile.exists()) throw IOException()
                    removeRetiredAliases(keyStore(), id, null)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (_: IOException) {
            result.error("credential_unavailable", null, null)
        } catch (_: GeneralSecurityException) {
            result.error("credential_unavailable", null, null)
        } catch (_: JSONException) {
            result.error("credential_unavailable", null, null)
        } catch (_: IllegalArgumentException) {
            result.error("credential_unavailable", null, null)
        } catch (_: ProviderException) {
            result.error("credential_unavailable", null, null)
        } finally {
            supplied?.fill(0)
        }
    }

    private fun traceHostedStage(stage: String) {
        if (activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            // Fixed event names are used by the hosted device acceptance.
            Log.d("PocketOpsVault", stage)
        }
    }

    @Suppress("DEPRECATION")
    private fun begin(request: Request) {
        val intent = try {
            keyguard?.createConfirmDeviceCredentialIntent("解锁 PocketOps", "使用设备锁屏凭据授权这一次操作")
        } catch (_: SecurityException) {
            null
        }
        if (keyguard?.isDeviceSecure != true || intent == null) {
            traceHostedStage("prompt-no-secure-intent")
            request.plaintext?.fill(0)
            request.result.error("device_lock", null, null)
            return
        }
        if (!activity.isResumedForLocalOperations || promptOutstanding) {
            traceHostedStage(if (promptOutstanding) "prompt-busy" else "prompt-app-not-resumed")
            request.plaintext?.fill(0)
            request.result.error("cancelled", null, null)
            return
        }
        pending = request
        promptOutstanding = true
        handler.postDelayed(expire, PROMPT_TIMEOUT_MS)
        try {
            activity.startActivityForResult(intent, CONFIRM_CREDENTIAL)
            traceHostedStage("prompt-launched")
        } catch (_: android.content.ActivityNotFoundException) {
            traceHostedStage("prompt-activity-missing")
            promptOutstanding = false
            cancelPending()
        } catch (_: SecurityException) {
            traceHostedStage("prompt-activity-denied")
            promptOutstanding = false
            cancelPending()
        }
    }

    fun onActivityResult(requestCode: Int, code: Int): Boolean {
        if (requestCode != CONFIRM_CREDENTIAL) return false
        traceHostedStage(if (code == Activity.RESULT_OK) "prompt-approved" else "prompt-cancelled")
        promptOutstanding = false
        if (code != Activity.RESULT_OK) cancelPending()
        else if (activity.isResumedForLocalOperations) onResumed()
        // FlutterActivity receives the result before resuming on most devices.
        return true
    }

    fun onResumed() {
        val request = pending ?: return
        if (promptOutstanding) return
        if (request.isExpired) {
            traceHostedStage("request-expired")
            cancelPending()
            return
        }
        pending = null
        handler.removeCallbacks(expire)
        try {
            if (keyguard?.isDeviceSecure != true || keyguard.isDeviceLocked) {
                traceHostedStage("request-device-locked")
                request.result.error("device_lock", null, null)
                return
            }
            if (request.plaintext != null) {
                val cleanupComplete = rotate(request.identity, request.plaintext, request.publicKey)
                traceHostedStage(if (cleanupComplete) "save-succeeded" else "save-cleanup-pending")
                request.result.success(cleanupComplete)
            } else {
                val plaintext = decrypt(request.identity)
                try {
                    traceHostedStage("decrypt-succeeded")
                    request.result.success(plaintext)
                } finally {
                    plaintext.fill(0)
                }
            }
        } catch (_: android.security.keystore.UserNotAuthenticatedException) {
            traceHostedStage("request-auth-unavailable")
            request.result.error("device_locked", null, null)
        } catch (_: android.security.keystore.KeyPermanentlyInvalidatedException) {
            traceHostedStage("request-key-invalidated")
            request.result.error("credential_unavailable", null, null)
        } catch (_: GeneralSecurityException) {
            traceHostedStage("request-failed")
            request.result.error("credential_unavailable", null, null)
        } catch (_: WriteUnconfirmed) {
            traceHostedStage("request-failed")
            request.result.error("credential_unconfirmed", null, null)
        } catch (_: IOException) {
            traceHostedStage("request-failed")
            request.result.error("credential_unavailable", null, null)
        } catch (_: JSONException) {
            traceHostedStage("request-failed")
            request.result.error("credential_unavailable", null, null)
        } catch (_: IllegalArgumentException) {
            traceHostedStage("request-failed")
            request.result.error("credential_unavailable", null, null)
        } catch (_: ProviderException) {
            traceHostedStage("request-failed")
            request.result.error("credential_unavailable", null, null)
        } finally {
            request.plaintext?.fill(0)
        }
    }

    fun cancelPending() {
        handler.removeCallbacks(expire)
        val request = pending ?: return
        pending = null
        request.plaintext?.fill(0)
        request.result.error("cancelled", null, null)
    }

    private fun identity(call: MethodCall): Identity {
        val id = credentialId(call)
        val binding = call.argument<String>("binding") ?: throw IOException()
        if (binding.length !in 1..1024) throw IOException()
        return Identity(id, binding)
    }

    private fun credentialId(call: MethodCall): String {
        val id = call.argument<String>("id") ?: throw IOException()
        if (!idPattern.matches(id)) throw IOException()
        return id
    }

    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private fun file(id: String) = AtomicFile(File(directory, "$id.json"))

    private fun row(identity: Identity): Row? {
        val raw = try {
            file(identity.id).readFully()
        } catch (_: FileNotFoundException) {
            return null
        }
        if (raw.size > MAX_ROW) throw IOException()
        val data = JSONObject(raw.toString(Charsets.UTF_8))
        val alias = data.getString("alias")
        if (data.getInt("version") != 1 || !alias.startsWith("$ALIAS_PREFIX${identity.id}.") ||
            data.getString("binding") != identity.binding
        ) throw IOException()
        val iv = Base64.decode(data.getString("iv"), Base64.NO_WRAP)
        val ciphertext = Base64.decode(data.getString("ciphertext"), Base64.NO_WRAP)
        if (iv.size != 12 || ciphertext.size !in 17..MAX_SECRET + 16) throw IOException()
        return Row(alias, data.optString("publicKey").ifEmpty { null }, iv, ciphertext)
    }

    private fun aad(identity: Identity, alias: String, publicKey: String?): ByteArray =
        JSONObject().put("version", 1).put("binding", identity.binding).put("alias", alias)
            .put("publicKey", publicKey ?: "").toString().toByteArray(Charsets.UTF_8)

    private fun decrypt(identity: Identity): ByteArray {
        traceHostedStage("decrypt")
        val stored = row(identity) ?: throw IOException()
        val key = keyStore().getKey(stored.alias, null) as? SecretKey ?: throw GeneralSecurityException()
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, stored.iv))
        cipher.updateAAD(aad(identity, stored.alias, stored.publicKey))
        return cipher.doFinal(stored.ciphertext)
    }

    private fun rotate(identity: Identity, plaintext: ByteArray, publicKey: String?): Boolean {
        val alias = "$ALIAS_PREFIX${identity.id}.${UUID.randomUUID()}"
        val ks = keyStore()
        var committed = false
        try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, generate(alias))
            cipher.updateAAD(aad(identity, alias, publicKey))
            val ciphertext = cipher.doFinal(plaintext)
            val newRow = JSONObject()
                .put("version", 1).put("binding", identity.binding).put("alias", alias)
                .put("iv", Base64.encodeToString(cipher.iv, Base64.NO_WRAP))
                .put("ciphertext", Base64.encodeToString(ciphertext, Base64.NO_WRAP))
                .put("publicKey", publicKey ?: "")
            if ((!directory.isDirectory && !directory.mkdirs())) throw IOException()
            val file = file(identity.id)
            val encoded = newRow.toString().toByteArray(Charsets.UTF_8)
            val stream = file.startWrite()
            try {
                stream.write(encoded)
                stream.fd.sync()
                file.finishWrite(stream)
                // The atomic switch has happened. Keep the new key even if
                // the subsequent readback encounters an I/O failure.
                committed = true
            } catch (error: IOException) {
                file.failWrite(stream)
                throw error
            }
            val verified = try {
                file.readFully().contentEquals(encoded)
            } catch (_: IOException) {
                false
            } catch (_: SecurityException) {
                false
            }
            if (!verified) throw WriteUnconfirmed()
        } finally {
            if (!committed) ks.deleteEntry(alias)
        }
        return try {
            removeRetiredAliases(ks, identity.id, alias)
            true
        } catch (_: GeneralSecurityException) {
            false
        } catch (_: ProviderException) {
            false
        }
    }

    private fun removeRetiredAliases(ks: KeyStore, id: String, keep: String?) {
        val prefix = "$ALIAS_PREFIX$id."
        val retired = ks.aliases().toList().filter { it.startsWith(prefix) && it != keep }
        for (alias in retired) ks.deleteEntry(alias)
    }

    @Suppress("DEPRECATION")
    private fun generate(alias: String): SecretKey {
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(256)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .setUserAuthenticationRequired(true)
        if (Build.VERSION.SDK_INT >= 30) {
            spec.setUserAuthenticationParameters(30, KeyProperties.AUTH_DEVICE_CREDENTIAL)
        } else {
            spec.setUserAuthenticationValidityDurationSeconds(30)
        }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(spec.build())
            generateKey()
        }
    }

    private companion object {
        const val CONFIRM_CREDENTIAL = 7292
        const val PROMPT_TIMEOUT_MS = 35_000L
        const val MAX_SECRET = 64 * 1024
        const val MAX_ROW = 96 * 1024
        const val ALIAS_PREFIX = "pocketops.candidate.ssh.v1."
        const val TRANSFORMATION = "AES/GCM/NoPadding"
    }
}
