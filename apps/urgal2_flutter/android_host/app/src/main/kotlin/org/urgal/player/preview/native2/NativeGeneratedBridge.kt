package org.urgal.player.preview.native2

import android.view.Surface

/** JNI boundary only; the native owner retains the ANativeWindow, GPU and clock. */
class NativeGeneratedBridge {
    init { System.loadLibrary("urgal_android_adapter") }
    external fun nativeStart(session: Long): Int
    external fun nativeDraw(surface: Surface, session: Long, epoch: Long, width: Int, height: Int, confirm: Boolean): Int
    // Main-thread scalar admission barrier (40 ms), NOT GPU retirement.
    external fun nativeInvalidate(session: Long, epoch: Long): Int
    // Owner HandlerThread only: verified drain and native-window drop.
    external fun nativeRetire(session: Long, epoch: Long): Int
    external fun nativeClose(session: Long): Int
}
