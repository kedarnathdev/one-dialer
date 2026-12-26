package com.syedarhamraza.dialer

import android.app.Application
import android.os.SystemClock
import io.flutter.FlutterInjector

class DialerApplication : Application() {
    override fun onCreate() {
        createdAt = SystemClock.uptimeMillis()
        super.onCreate()
        // Loads Flutter's native library and snapshot in the background while Android creates the
        // first activity or service, so the engine they start waits less (as DialerInCallService
        // does for calls). A failure here (a sideload missing libflutter.so) surfaces later, where
        // the engine starts; it must never take down the process, or calls would go with it.
        runCatching { FlutterInjector.instance().flutterLoader().startInitialization(this) }
    }

    companion object {
        /** When this process's [onCreate] ran (uptime ms), for [com.syedarhamraza.dialer.telecom.CallOpenTrace]. */
        var createdAt = 0L
            private set
        /** Nothing to wait for now that there is no Firebase; kept so callers still compile. */
        fun awaitFirebase() {}
    }
}
