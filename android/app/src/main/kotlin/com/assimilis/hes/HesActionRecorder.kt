package com.assimilis.hes

import android.graphics.Rect
import android.view.accessibility.AccessibilityEvent

/**
 * Privacy-safe "Follow Me" action recorder wired into AgentAccessibilityService.
 * Captures user clicks, text entries, scrolls and app switches so HES can compile them into reusable Scripts.
 * Never records password inputs (`node.isPassword`) or HES's own package.
 */
object HesActionRecorder {
    @Volatile var recording: Boolean = false
        private set(v) { field = v; AgentAccessibilityService.instance?.listen() }

    private val lock = Any()
    private val events = mutableListOf<Map<String, Any?>>()
    private const val MAX_EVENTS = 120

    fun start(): Boolean {
        if (!AgentAccessibilityService.isRunning()) return false
        synchronized(lock) {
            events.clear()
            recording = true
        }
        return true
    }

    fun peek(): List<Map<String, Any?>> = synchronized(lock) { events.toList() }

    fun stop(): List<Map<String, Any?>> = synchronized(lock) {
        recording = false
        val copy = events.toList()
        events.clear()
        copy
    }

    fun onEvent(event: AccessibilityEvent) {
        if (!recording) return
        val pkg = event.packageName?.toString().orEmpty()
        if (pkg.isEmpty() || pkg == "com.assimilis.hes") return
        val node = event.source
        if (node?.isPassword == true) {
            runCatching { node.recycle() }
            return
        }
        try {
            when (event.eventType) {
                AccessibilityEvent.TYPE_VIEW_CLICKED -> {
                    var text = node?.text?.toString() ?: node?.contentDescription?.toString() ?: ""
                    if (text.isEmpty() && event.text.isNotEmpty()) text = event.text.joinToString(" ")
                    val rect = Rect()
                    node?.getBoundsInScreen(rect)
                    val cx = rect.centerX()
                    val cy = rect.centerY()
                    if (text.isNotEmpty() || cx != 0 || cy != 0) {
                        add(
                            mapOf(
                                "type" to "click",
                                "package" to pkg,
                                "text" to text.take(120),
                                "viewId" to (node?.viewIdResourceName ?: ""),
                                "x" to cx,
                                "y" to cy,
                                "isPassword" to false,
                                "at" to System.currentTimeMillis(),
                            )
                        )
                    }
                }
                AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> {
                    val text = event.text.joinToString(" ").trim()
                    if (text.isNotEmpty() && !text.all { it == '•' || it == '*' }) {
                        add(
                            mapOf(
                                "type" to "text",
                                "package" to pkg,
                                "text" to text.take(200),
                                "viewId" to (node?.viewIdResourceName ?: ""),
                                "isPassword" to false,
                                "at" to System.currentTimeMillis(),
                            )
                        )
                    }
                }
                AccessibilityEvent.TYPE_VIEW_SCROLLED -> {
                    add(
                        mapOf(
                            "type" to "scroll",
                            "package" to pkg,
                            "at" to System.currentTimeMillis(),
                        )
                    )
                }
            }
        } finally {
            runCatching { node?.recycle() }
        }
    }

    private fun add(ev: Map<String, Any?>) {
        synchronized(lock) {
            if (events.size >= MAX_EVENTS) events.removeAt(0)
            events.add(ev)
        }
    }
}
