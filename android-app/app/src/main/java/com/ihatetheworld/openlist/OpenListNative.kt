package com.ihatetheworld.openlist

object OpenListNative {
    init {
        System.loadLibrary("openlist")
    }

    external fun nativeStart(dataDir: String): Int
    external fun nativeIsRunning(): Int
    external fun nativeShutdown()
}
