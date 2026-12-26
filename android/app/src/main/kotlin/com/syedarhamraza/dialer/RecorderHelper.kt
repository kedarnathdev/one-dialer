package com.syedarhamraza.dialer

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The one fact about this install the arming command needs: where this app's own APK lives.
 *
 * The command used to work that out on the phone with `$(pm path …)`, which meant the string had
 * to survive the computer's shell as well as the phone's. It did not: the computer expanded it
 * first, found no `pm`, and handed the phone an empty CLASSPATH. Passing the literal path from
 * here removes the substitution, and with it the whole class of quoting bug.
 */
internal object RecorderHelper {
    private var channel: MethodChannel? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        if (channel != null) return
        val apk = context.applicationContext.packageCodePath
        val ch = MethodChannel(messenger, "prism/recorder")
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "apkPath" -> result.success(apk)
                else -> result.notImplemented()
            }
        }
        channel = ch
    }
}
