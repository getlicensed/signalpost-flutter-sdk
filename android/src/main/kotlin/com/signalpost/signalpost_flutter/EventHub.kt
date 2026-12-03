package com.signalpost.signalpost_flutter

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.EventChannel

/**
 * Process-wide event sink shared by the plugin and the messaging service.
 * Sink and buffer are touched only on the main thread.
 */
internal object EventHub {
    private const val MAX_BUFFERED = 100

    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private val buffer = ArrayDeque<Map<String, Any?>>()

    @Volatile
    var isListening = false
        private set

    fun listen(newSink: EventChannel.EventSink) {
        sink = newSink
        isListening = true
        while (buffer.isNotEmpty()) deliver(newSink, buffer.removeFirst())
    }

    /** Only the engine that owns the current sink can clear it. */
    fun cancel(owner: EventChannel.EventSink?) {
        if (owner == null || owner !== sink) return
        sink = null
        isListening = false
    }

    /** Events emitted with [bufferWithoutListener] false are dropped while nobody listens. */
    fun emit(event: Map<String, Any?>, bufferWithoutListener: Boolean = true) {
        main.post {
            val s = sink
            when {
                s != null -> deliver(s, event)
                bufferWithoutListener -> {
                    if (buffer.size == MAX_BUFFERED) buffer.removeFirst()
                    buffer.addLast(event)
                }
            }
        }
    }

    private fun deliver(s: EventChannel.EventSink, event: Map<String, Any?>) {
        try {
            s.success(event)
        } catch (t: Throwable) {
            Log.e(TAG, "Could not deliver ${event["type"]} event", t)
        }
    }
}

internal const val TAG = "Signalpost"
