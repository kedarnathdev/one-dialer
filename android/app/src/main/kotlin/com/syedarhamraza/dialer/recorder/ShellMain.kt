package com.syedarhamraza.dialer.recorder

import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The privileged half of call recording. It runs as the shell user (uid 2000), which is the only
 * uid on a stock phone that holds CAPTURE_AUDIO_OUTPUT, so it can open the call's audio at all.
 *
 * Started from a computer over USB and then left alone. The app prints the exact command with the
 * APK path, folder and token already in it; the shape is:
 *
 *   adb shell 'CLASSPATH=<apk> setsid app_process /system/bin \
 *     com.syedarhamraza.dialer.recorder.ShellMain <dir> <token> > <dir>/boot.log 2>&1 &'
 *
 * `setsid` matters: adbd kills a plain shell command's process group when the command returns, and
 * without it the helper dies the moment the adb command exits.
 *
 * No socket. A socket would need the INTERNET permission in the app, and Prism asks for no network
 * permission at all, so the helper and the app talk through files in the app's own external
 * directory, which both uids can reach:
 *
 *   <dir>/ctl          the app writes "start <token> <file>" or "stop <token>"
 *   <dir>/<file>.wav   the helper writes 16-bit mono PCM, header patched when it stops
 *   <dir>/<file>.log   the helper's result: source used, bytes captured, whether it was silent
 *   <dir>/armed        the helper's heartbeat: pid, start time and token, rewritten every 20s
 */
object ShellMain {
    /** 48 kHz mono: what the call audio is, and small enough for a phone call's length. */
    private const val SAMPLE_RATE = 48_000
    private const val CHANNEL = AudioFormat.CHANNEL_IN_MONO
    private const val ENCODING = AudioFormat.ENCODING_PCM_16BIT

    /** Three seconds of exact zeros means the source is blocked, not that the line is quiet. */
    private const val SILENT_PROBE_BYTES = SAMPLE_RATE * 3 * 2

    /** How often the WAV header is rewritten while recording, so a killed helper leaves a valid file. */
    private const val HEADER_REFRESH_MS = 2_000L

    /** How often the armed file is rewritten. The app allows three of these before calling it dead. */
    private const val HEARTBEAT_MS = 20_000L

    /**
     * The tiers, in the order they are tried. A tier that cannot hear the other person is never
     * chosen silently: if the chain has to settle for the microphone, the log says so in a line
     * the app shows.
     */
    private const val TIER_CALL = "voice-call"
    private const val TIER_MIXED = "uplink+downlink"
    private const val TIER_COMM = "voice-communication"
    private const val TIER_MIC = "mic"

    @JvmStatic
    fun main(args: Array<String>) {
        val dir = args.getOrNull(0)?.let(::File)
        val token = args.getOrNull(1)
        if (dir == null || token.isNullOrBlank()) {
            System.err.println("usage: ShellMain <dir> <token>")
            return
        }
        dir.mkdirs()
        val armed = File(dir, "armed")

        // A heartbeat, not a birth certificate: the app cannot inspect another user's process, so
        // freshness of this file is the only liveness signal it can trust. Rewritten below.
        fun beat() {
            runCatching {
                armed.writeText(
                    "pid=${android.os.Process.myPid()}\n" +
                        "since=${System.currentTimeMillis()}\n" +
                        "token=$token\n",
                )
            }
        }
        beat()

        val running = AtomicBoolean(true)
        Runtime.getRuntime().addShutdownHook(
            Thread {
                running.set(false)
                armed.delete()
            },
        )

        val ctl = File(dir, "ctl")
        var session: Session? = null
        var lastBeat = System.currentTimeMillis()
        while (running.get()) {
            if (System.currentTimeMillis() - lastBeat > HEARTBEAT_MS) {
                beat()
                lastBeat = System.currentTimeMillis()
            }
            val line = runCatching { if (ctl.exists()) ctl.readText().trim() else "" }.getOrDefault("")
            when {
                line.startsWith("start ") -> {
                    val parts = line.split(' ')
                    if (parts.size >= 3 && parts[1] == token && session == null) {
                        session = Session(dir, parts[2]).also { it.start() }
                        ctl.writeText("recording $token")
                    }
                }
                line.startsWith("stop") && session != null -> {
                    session?.stop()
                    session = null
                    ctl.writeText("idle $token")
                }
            }
            Thread.sleep(120)
        }
        session?.stop()
    }

    /** One call's recording: picks a source, writes a WAV, reports what happened. */
    private class Session(private val dir: File, private val name: String) {
        private val file = File(dir, "$name.wav")
        private val log = File(dir, "$name.log")
        private var thread: Thread? = null
        @Volatile private var stop = false

        private var bytes = 0L
        private var uplinkBytes = 0L
        private var downlinkBytes = 0L
        private var source = "none"
        private var farEnd = "unknown"

        /** Every source that was tried and came back as pure silence, in the order tried. */
        private val blocked = mutableListOf<String>()

        fun start() {
            log.writeText("state=starting\n")
            thread = Thread { capture() }.apply { isDaemon = true; start() }
        }

        private fun capture() {
            try {
                // 1. The call's own audio, both sides in one stream. Nothing beats this when the
                //    phone allows it.
                if (single(TIER_CALL, MediaRecorder.AudioSource.VOICE_CALL)) return

                // 2. The two directions captured separately and added together. This is the tier
                //    that still hears the other person when VOICE_CALL is refused, and it is the
                //    one that was missing: without it the chain fell through to the microphone,
                //    which records only the near end.
                if (mixed()) return

                // 3. The call audio path as the phone defines it for VoIP. May carry both sides.
                if (single(TIER_COMM, MediaRecorder.AudioSource.VOICE_COMMUNICATION)) return

                // 4. Last resort. It cannot hear the other person, so it is labelled as such
                //    everywhere: the log, and the app's row for this recording.
                if (single(TIER_MIC, MediaRecorder.AudioSource.MIC, nearEndOnly = true)) return

                log.appendText(
                    buildString {
                        append("state=failed\n")
                        append("reason=no-source\n")
                        append("source=none\n")
                        append("bytes=0\n")
                        append("blockedAll=${blocked.joinToString(",")}\n")
                    },
                )
            } catch (e: Exception) {
                log.appendText("state=failed\nreason=${e.javaClass.simpleName}\n")
            }
        }

        /** One AudioRecord, opened and probed. Returns true when it was the tier that recorded. */
        private fun single(label: String, source: Int, nearEndOnly: Boolean = false): Boolean {
            val record = open(source) ?: return false
            return try {
                if (!probe(record, label)) {
                    record.stop()
                    record.release()
                    return false
                }
                this.source = label
                farEnd = if (nearEndOnly) "no" else "yes"
                log.appendText("state=recording\nsource=$label\nfarEnd=$farEnd\n")
                val minBuffer = bufferSize()
                val out = openFile()
                val buf = ByteArray(minBuffer)
                var lastHeader = System.currentTimeMillis()
                try {
                    while (!stop) {
                        val n = record.read(buf, 0, buf.size)
                        if (n <= 0) continue
                        out.write(buf, 0, n)
                        bytes += n
                        uplinkBytes += n
                        // Rewrite the header as we go: if this process is killed (the phone's
                        // developer-options switch does exactly that), the file on disk is still a
                        // valid WAV instead of one that claims to be empty.
                        if (System.currentTimeMillis() - lastHeader > HEADER_REFRESH_MS) {
                            writeHeader(out, bytes)
                            out.seek(out.length())
                            lastHeader = System.currentTimeMillis()
                        }
                    }
                } finally {
                    runCatching { record.stop(); record.release() }
                    finish(out)
                }
                true
            } catch (e: Exception) {
                log.appendText("state=failed\nreason=${e.javaClass.simpleName}\n")
                runCatching { record.release() }
                false
            }
        }

        /**
         * Both directions at once, added together sample by sample.
         *
         * The near end comes from the call's uplink; the far end from its downlink. When the
         * downlink refuses to open or returns only zeros, the recording continues with what it has
         * but says so: a file with no far end is a different problem from a file with no audio,
         * and telling them apart is the whole point of logging both byte counts.
         */
        private fun mixed(): Boolean {
            val up = open(MediaRecorder.AudioSource.VOICE_UPLINK) ?: open(MediaRecorder.AudioSource.MIC)
                ?: return false
            val down = open(MediaRecorder.AudioSource.VOICE_DOWNLINK)
            if (down == null) {
                blocked += "downlink-unavailable"
                runCatching { up.release() }
                return false
            }
            val size = bufferSize()
            val upBuf = ByteArray(size)
            val downBuf = ByteArray(size)
            return try {
                if (!probe(up, "uplink")) {
                    runCatching { up.release(); down.release() }
                    return false
                }
                // The downlink may legitimately be silent before the other person speaks, so it is
                // not probed away: it is started and its bytes are counted.
                down.startRecording()
                if (down.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                    blocked += "downlink-refused"
                    runCatching { up.release(); down.release() }
                    return false
                }
                source = TIER_MIXED
                farEnd = "unknown"
                log.appendText("state=recording\nsource=$TIER_MIXED\n")
                val out = openFile()
                var lastHeader = System.currentTimeMillis()
                try {
                    while (!stop) {
                        val nUp = up.read(upBuf, 0, upBuf.size)
                        val nDown = down.read(downBuf, 0, downBuf.size)
                        val n = minOf(nUp.coerceAtLeast(0), nDown.coerceAtLeast(0))
                        if (n > 0) {
                            val mixedBytes = ByteArray(n)
                            var i = 0
                            while (i + 1 < n) {
                                val a = ((upBuf[i].toInt() and 0xff) or (upBuf[i + 1].toInt() shl 8)).toShort()
                                val b = ((downBuf[i].toInt() and 0xff) or (downBuf[i + 1].toInt() shl 8)).toShort()
                                val sum = (a + b).coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                                mixedBytes[i] = (sum and 0xff).toByte()
                                mixedBytes[i + 1] = ((sum shr 8) and 0xff).toByte()
                                i += 2
                            }
                            out.write(mixedBytes, 0, n)
                            bytes += n
                            uplinkBytes += nUp
                            downlinkBytes += nDown
                        } else if (nUp > 0) {
                            // No downlink data this pass: keep the near end rather than drop it.
                            out.write(upBuf, 0, nUp)
                            bytes += nUp
                            uplinkBytes += nUp
                        }
                        if (System.currentTimeMillis() - lastHeader > HEADER_REFRESH_MS) {
                            writeHeader(out, bytes)
                            out.seek(out.length())
                            lastHeader = System.currentTimeMillis()
                        }
                    }
                } finally {
                    runCatching { up.stop(); up.release() }
                    runCatching { down.stop(); down.release() }
                    // Whether the other person actually arrived, judged on bytes rather than hope.
                    farEnd = if (downlinkBytes > SAMPLE_RATE) "yes" else "no"
                    finish(out)
                }
                true
            } catch (e: Exception) {
                log.appendText("state=failed\nreason=${e.javaClass.simpleName}\n")
                runCatching { up.release(); down.release() }
                false
            }
        }

        private fun open(source: Int): AudioRecord? {
            val record = runCatching {
                AudioRecord.Builder()
                    .setAudioSource(source)
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setSampleRate(SAMPLE_RATE)
                            .setChannelMask(CHANNEL)
                            .setEncoding(ENCODING)
                            .build(),
                    )
                    .setBufferSizeInBytes(bufferSize() * 2)
                    .build()
            }.getOrNull() ?: return null
            if (record.state != AudioRecord.STATE_INITIALIZED) {
                record.release()
                return null
            }
            record.startRecording()
            if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                record.release()
                return null
            }
            return record
        }

        /** Reads three seconds and reports whether any of it was not an exact zero. */
        private fun probe(record: AudioRecord, label: String): Boolean {
            val buf = ByteArray(bufferSize())
            var read = 0
            while (read < SILENT_PROBE_BYTES && !stop) {
                val n = record.read(buf, 0, buf.size)
                if (n <= 0) break
                read += n
                if (!buf.copyOf(n).all { it == 0.toByte() }) return true
            }
            blocked += label
            log.appendText("blocked=$label\n")
            return false
        }

        private fun bufferSize(): Int =
            AudioRecord.getMinBufferSize(SAMPLE_RATE, CHANNEL, ENCODING).coerceAtLeast(4096)

        private fun openFile(): RandomAccessFile {
            val out = RandomAccessFile(file, "rw")
            out.setLength(0)
            out.write(ByteArray(44)) // WAV header, patched in finish()
            return out
        }

        private fun finish(out: RandomAccessFile) {
            runCatching {
                writeHeader(out, bytes)
                out.close()
            }
            log.appendText(
                buildString {
                    append("state=done\n")
                    append("source=$source\n")
                    append("farEnd=$farEnd\n")
                    append("bytes=$bytes\n")
                    append("bytesUplink=$uplinkBytes\n")
                    append("bytesDownlink=$downlinkBytes\n")
                    append("seconds=${bytes / (SAMPLE_RATE * 2)}\n")
                    append("silent=${bytes < SAMPLE_RATE}\n")
                    if (blocked.isNotEmpty()) append("blocked=${blocked.joinToString(",")}\n")
                },
            )
        }

        private fun writeHeader(f: RandomAccessFile, dataBytes: Long) {
            val h = wavHeader(dataBytes)
            f.seek(0)
            f.write(h)
        }

        fun stop() {
            stop = true
            runCatching { thread?.join(4000) }
        }

        private fun wavHeader(dataBytes: Long): ByteArray {
            val total = dataBytes + 36
            fun le32(v: Long) = byteArrayOf(
                (v and 0xff).toByte(), ((v shr 8) and 0xff).toByte(),
                ((v shr 16) and 0xff).toByte(), ((v shr 24) and 0xff).toByte(),
            )
            fun le16(v: Int) = byteArrayOf((v and 0xff).toByte(), ((v shr 8) and 0xff).toByte())
            val byteRate = SAMPLE_RATE * 2
            return "RIFF".toByteArray() + le32(total) + "WAVEfmt ".toByteArray() +
                le32(16) + le16(1) + le16(1) + le32(SAMPLE_RATE.toLong()) + le32(byteRate.toLong()) +
                le16(2) + le16(16) + "data".toByteArray() + le32(dataBytes)
        }
    }
}
