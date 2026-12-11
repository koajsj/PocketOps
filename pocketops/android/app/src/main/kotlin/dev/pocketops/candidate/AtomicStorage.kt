package dev.pocketops.candidate

import android.util.AtomicFile
import java.io.DataInputStream
import java.io.IOException

internal fun AtomicFile.readBounded(maxBytes: Int): ByteArray =
    openRead().use { input ->
        val size = input.channel.size()
        if (size !in 1L..maxBytes.toLong()) throw IOException()
        ByteArray(size.toInt()).also { bytes ->
            DataInputStream(input).readFully(bytes)
            if (input.read() != -1) throw IOException()
        }
    }
