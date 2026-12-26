package com.syedarhamraza.dialer

import android.content.Context
import android.media.MediaPlayer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Plays a finished recording. Nothing more: the helper writes ordinary WAV files, so Android's own
 * MediaPlayer is the whole player, and no audio library comes into the build for it.
 *
 * One player for the app, because two recordings playing at once is never what someone meant. A
 * file that cannot be prepared (still being written, or truncated by a dead helper) comes back as
 * an error the screen turns into a sentence, never as silence.
 */
internal object RecorderPlayback {
    private var player: MediaPlayer? = null
    private var channel: MethodChannel? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        if (channel != null) return
        val app = context.applicationContext
        val ch = MethodChannel(messenger, "prism/playback")
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "play" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("no_path", "No recording was given.", null)
                    } else {
                        try {
                            stop()
                            val p = MediaPlayer()
                            p.setDataSource(path)
                            p.setOnCompletionListener { stop() }
                            p.prepare()
                            p.start()
                            player = p
                            result.success(p.duration)
                        } catch (e: Exception) {
                            stop()
                            result.error("play_failed", e.message ?: e.javaClass.simpleName, null)
                        }
                    }
                }
                "stop" -> {
                    stop()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        channel = ch
    }

    private fun stop() {
        val p = player ?: return
        player = null
        runCatching { if (p.isPlaying) p.stop() }
        runCatching { p.release() }
    }
}
