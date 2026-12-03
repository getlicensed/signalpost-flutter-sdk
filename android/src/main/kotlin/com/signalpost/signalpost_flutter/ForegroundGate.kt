package com.signalpost.signalpost_flutter

import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Pairs `foreground` events with Dart's `completeForegroundDisplay` answer, and keeps held-back messages. */
internal object ForegroundGate {
    private const val TIMEOUT_SECONDS = 5L
    private const val MAX_HELD = 50

    private class Pending {
        val latch = CountDownLatch(1)
        @Volatile var display: Boolean? = null
    }

    private val pending = ConcurrentHashMap<String, Pending>()
    private val held = object : LinkedHashMap<String, PushMessage>() {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, PushMessage>?) = size > MAX_HELD
    }

    /** Blocks the calling (service) thread; returns whether to show the message now. No answer in time means show. */
    fun await(handle: String, message: PushMessage, announce: () -> Unit): Boolean {
        val p = Pending()
        pending[handle] = p
        try {
            announce()
            p.latch.await(TIMEOUT_SECONDS, TimeUnit.SECONDS)
        } finally {
            pending.remove(handle)
        }
        val display = p.display ?: true
        if (!display) synchronized(held) { held[handle] = message }
        return display
    }

    fun complete(handle: String, display: Boolean) {
        val p = pending[handle] ?: return
        p.display = display
        p.latch.countDown()
    }

    fun takeHeld(handle: String): PushMessage? = synchronized(held) { held.remove(handle) }
}
