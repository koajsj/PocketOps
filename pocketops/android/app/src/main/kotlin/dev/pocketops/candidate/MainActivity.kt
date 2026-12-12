package dev.pocketops.candidate

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var vault: CredentialVault
    private lateinit var local: LocalProfiles
    private lateinit var documents: DownloadDocuments
    private lateinit var lifecycleChannel: MethodChannel
    private val afterResume = mutableListOf<() -> Unit>()

    internal var isResumedForLocalOperations = false
        private set

    private val screenLock = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_SCREEN_OFF) closeWorkspace()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        setIntent(launcherIntent())
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) {
            if (::local.isInitialized) local.restoreState(savedInstanceState)
            if (::vault.isInitialized) vault.restoreState(savedInstanceState)
            if (::documents.isInitialized) documents.restoreState(savedInstanceState)
        }
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            registerReceiver(screenLock, IntentFilter(Intent.ACTION_SCREEN_OFF), Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(screenLock, IntentFilter(Intent.ACTION_SCREEN_OFF))
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        if (::local.isInitialized) local.saveState(outState)
        if (::vault.isInitialized) vault.saveState(outState)
        if (::documents.isInitialized) documents.saveState(outState)
    }

    override fun onNewIntent(intent: Intent) {
        val launcher = launcherIntent()
        setIntent(launcher)
        super.onNewIntent(launcher)
    }

    private fun launcherIntent() =
        Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)

    @Suppress("DEPRECATION")
    internal fun isSystemDocumentProvider(authority: String): Boolean {
        val provider = packageManager.resolveContentProvider(authority, 0) ?: return false
        val flags = ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP
        return provider.applicationInfo.flags and flags != 0
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        lifecycleChannel = MethodChannel(messenger, "dev.pocketops.candidate/lifecycle")
        local = LocalProfiles(this)
        vault = CredentialVault(this)
        documents = DownloadDocuments(this)
        val library = CommandLibraryStore(this)
        MethodChannel(messenger, "dev.pocketops.candidate/local").setMethodCallHandler(local::handle)
        MethodChannel(messenger, "dev.pocketops.candidate/vault").setMethodCallHandler(vault::handle)
        MethodChannel(messenger, "dev.pocketops.candidate/download").setMethodCallHandler(documents::handle)
        MethodChannel(messenger, "dev.pocketops.candidate/command_library").setMethodCallHandler(library::handle)
    }

    override fun onPostResume() {
        super.onPostResume()
        isResumedForLocalOperations = true
        if (::vault.isInitialized) vault.onResumed()
        val actions = afterResume.toList()
        afterResume.clear()
        actions.forEach { it() }
    }

    override fun onPause() {
        isResumedForLocalOperations = false
        if (::local.isInitialized) {
            local.suspendExport()
            local.suspendDocumentRead()
        }
        super.onPause()
    }

    override fun onStop() {
        if (!(::vault.isInitialized && vault.showingPrompt) &&
            !(::documents.isInitialized && documents.showingPicker)
        ) closeWorkspace()
        super.onStop()
    }

    internal fun whenResumed(action: () -> Unit) {
        if (isResumedForLocalOperations) action() else afterResume.add(action)
    }

    internal fun endSystemDialogGrace() {
        if (!isResumedForLocalOperations) closeWorkspace()
    }

    private fun closeWorkspace() {
        if (::vault.isInitialized) vault.cancelPending()
        if (::local.isInitialized) {
            local.suspendExport()
            local.suspendDocumentRead()
        }
        if (::documents.isInitialized) documents.suspendOperation()
        if (::lifecycleChannel.isInitialized) lifecycleChannel.invokeMethod("background", null)
    }

    @Deprecated("Uses Android system UI for device authorization and scoped documents.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if ((::vault.isInitialized && vault.onActivityResult(requestCode, resultCode)) ||
            (::documents.isInitialized && documents.onActivityResult(requestCode, resultCode, data)) ||
            (::local.isInitialized && local.onActivityResult(requestCode, resultCode, data))
        ) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        unregisterReceiver(screenLock)
        closeWorkspace()
        if (::local.isInitialized) local.close()
        if (::documents.isInitialized) documents.close()
        afterResume.clear()
        super.onDestroy()
    }
}
