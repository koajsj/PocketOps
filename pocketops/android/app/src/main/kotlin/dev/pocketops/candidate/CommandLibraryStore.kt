package dev.pocketops.candidate

import android.content.Context
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

/** Persists only the public built-in template identifiers and submission times. */
class CommandLibraryStore(context: Context) {
    private val preferences = context.getSharedPreferences("command_library", Context.MODE_PRIVATE)
    private val allowedIds = setOf(
        "disk", "block-devices", "effective-account", "memory", "load", "cpu",
        "large-dirs", "connections", "listening", "containers", "images",
        "services", "status", "failed", "journal", "journal-errors",
        "apt-updates", "dnf-updates",
        "working-dir", "directory-list", "mounts", "processes", "interfaces", "routes",
        "dns-config", "ssh-service", "podman-containers", "container-stats", "docker-version",
        "apt-installed", "nginx-version", "caddy-version", "backup-space",
        "route-diagnosis", "certificate-dates", "compose-projects", "podman-version", "rpm-installed",
    )

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "load" -> load(result)
            "save" -> save(call, result)
            else -> result.notImplemented()
        }
    }

    private fun load(result: MethodChannel.Result) {
        val favorites = preferences.getStringSet("favorites", emptySet()).orEmpty()
            .filter(allowedIds::contains).sorted()
        val rawHistory = preferences.getString("history", "[]").orEmpty()
        try {
            val array = JSONArray(rawHistory)
            val history = mutableListOf<Map<String, Any>>()
            for (index in 0 until minOf(array.length(), 50)) {
                val entry = array.optJSONObject(index) ?: continue
                val id = entry.optString("id")
                val timestamp = entry.optLong("timestamp", -1)
                if (id in allowedIds && timestamp >= 0) {
                    history.add(mapOf("id" to id, "timestamp" to timestamp))
                }
            }
            result.success(mapOf("favorites" to favorites, "history" to history))
        } catch (error: org.json.JSONException) {
            result.error("CORRUPT_LIBRARY", "命令收藏或历史无法读取。", null)
        }
    }

    private fun save(call: MethodCall, result: MethodChannel.Result) {
        val favorites = call.argument<List<*>>("favorites")
        val history = call.argument<List<*>>("history")
        if (favorites == null || history == null || favorites.size > allowedIds.size || history.size > 50 ||
            favorites.any { it !is String || it !in allowedIds }) {
            result.error("INVALID_LIBRARY", "命令收藏或历史格式无效。", null)
            return
        }
        val array = JSONArray()
        for (item in history) {
            val entry = item as? Map<*, *>
            val id = entry?.get("id") as? String
            val timestamp = entry?.get("timestamp") as? Number
            if (id !in allowedIds || timestamp == null || timestamp.toLong() < 0) {
                result.error("INVALID_LIBRARY", "命令收藏或历史格式无效。", null)
                return
            }
            array.put(JSONObject().put("id", id).put("timestamp", timestamp.toLong()))
        }
        val saved = preferences.edit()
            .putStringSet("favorites", favorites.filterIsInstance<String>().toSet())
            .putString("history", array.toString())
            .commit()
        if (saved) result.success(null)
        else result.error("STORAGE_ERROR", "无法保存命令收藏或历史。", null)
    }
}
