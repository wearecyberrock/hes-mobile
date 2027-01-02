package com.assimilis.hes

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.Intent
import android.graphics.Bitmap
import android.hardware.HardwareBuffer
import android.graphics.Path
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.util.Base64
import android.view.Display
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import androidx.annotation.RequiresApi
import java.io.ByteArrayOutputStream

class AgentAccessibilityService : AccessibilityService() {

    private val ownPackageName = "com.assimilis.hes"

    /** Whether a window is off-limits to the navigator (see [seeSelf]). */
    private fun hidden(window: android.view.accessibility.AccessibilityWindowInfo, root: AccessibilityNodeInfo): Boolean {
        if (root.packageName?.toString() != ownPackageName) return false
        return !(seeSelf && window.type == android.view.accessibility.AccessibilityWindowInfo.TYPE_APPLICATION)
    }

    companion object {
        var instance: AgentAccessibilityService? = null
            private set
            
        var eventListener: ((Map<String, Any>) -> Unit)? = null
            set(v) { field = v; instance?.listen() }

        fun isRunning(): Boolean = instance != null

        /** Everything while actions are recorded, the address bar in a browser, otherwise only which app is in front. */
        fun eventTypes(recording: Boolean, browser: Boolean): Int = when {
            recording -> AccessibilityEvent.TYPES_ALL_MASK
            browser -> AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED or AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED or AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED
            else -> AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED
        }

        /**
         * True: the navigator also sees and works HES's own app window, so HES can operate its own screens. HES's
         * overlays (the SafetyGate Allow card, app locks, guard warnings, the Stop button) are accessibility overlays
         * and stay invisible to it either way, so it can never approve itself. Dart turns this off while a protected
         * HES page (Auto mode, Security, Upgrades, Built-in Linux) is open.
         */
        @Volatile var seeSelf = false
    }

    /** HES Focus Shield (warning ladder). Runs whenever this service is on, even with HES closed. */
    var guard: HesGuard? = null
        private set

    /** HES popups drawn over any app (HesAlerts). */
    val alerts by lazy { AlertOverlay(this) }

    private val screenReceiver = object : android.content.BroadcastReceiver() {
        override fun onReceive(c: android.content.Context?, i: Intent?) {
            guard?.setScreenOn(i?.action != Intent.ACTION_SCREEN_OFF)
            if (i?.action == Intent.ACTION_SCREEN_ON && c != null) {
                runCatching { HesAlerts.screenOn(c) }
                HesWebOverlay.ensureScheduler(c)
            }
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        guard = HesGuard(this).also { it.start() }
        HesTriggers.start(applicationContext)
        HesWebOverlay.ensureScheduler(this)
        val f = android.content.IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
        }
        runCatching { registerReceiver(screenReceiver, f) }
        listen()
    }

    // ── Woken only for what is needed: every event of every app would keep HES running all day ──

    private val rest = android.os.Handler(android.os.Looper.getMainLooper())
    private val settle = Runnable { listen() }
    private var handsUntil = 0L
    private var front: String? = null

    /** The navigator is at work: Android keeps its copy of the screen for the next half minute, which makes it fast. */
    fun hands() {
        val fresh = System.currentTimeMillis() > handsUntil
        handsUntil = System.currentTimeMillis() + 30_000
        rest.removeCallbacks(settle)
        rest.postDelayed(settle, 31_000)
        if (fresh) listen()
    }

    /** Android 13 and newer: before that, a service that skips events can be shown an old screen. */
    fun listen() {
        if (android.os.Build.VERSION.SDK_INT < 33) return
        val info = serviceInfo ?: return
        val types = eventTypes(eventListener != null || HesActionRecorder.recording, front?.let { isBrowser(it) } == true)
        runCatching {
            setCacheEnabled(System.currentTimeMillis() < handsUntil || types == AccessibilityEvent.TYPES_ALL_MASK)
            if (info.eventTypes != types) serviceInfo = info.apply { eventTypes = types }
        }
    }

    private val browsers = HashMap<String, Boolean>()

    /** A known browser, or any app that can open a plain https link (checked once per package). */
    private fun isBrowser(pkg: String): Boolean = browsers.getOrPut(pkg) {
        if (WebFilter.URL_BAR_IDS.containsKey(pkg)) return@getOrPut true
        runCatching {
            val i = android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("https://example.com"))
            packageManager.queryIntentActivities(i, 0).any { it.activityInfo.packageName == pkg }
        }.getOrDefault(false)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        if (event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            val p = event.packageName?.toString()
            if (p != null && p != front) { front = p; listen() }
            guard?.onForeground(p)
            HesSecurity.onForeground(this, p)
            if (p != null && p != ownPackageName) HesWebOverlay.tick(this, p)
            runCatching { HesAlerts.onApp(this, p) }
        }
        val pkg = event.packageName?.toString()
        if (pkg != null && guard != null && isBrowser(pkg) && (event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED ||
                event.eventType == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED || event.eventType == AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED)) {
            guard?.onBrowser(pkg, rootInActiveWindow)
        }
        if (HesActionRecorder.recording) {
            HesActionRecorder.onEvent(event)
        }
        val listener = eventListener ?: return
        
        // Filter out events from our own app so we don't record the Stop Overlay button clicks
        if (event.packageName?.toString() == "com.assimilis.hes") return
        
        when (event.eventType) {
            AccessibilityEvent.TYPE_VIEW_CLICKED -> {
                val node = event.source
                var text = node?.text?.toString() ?: node?.contentDescription?.toString() ?: ""
                if (text.isEmpty() && event.text.isNotEmpty()) {
                    text = event.text.joinToString(" ")
                }
                
                val rect = Rect()
                node?.getBoundsInScreen(rect)
                val cx = rect.centerX()
                val cy = rect.centerY()
                
                // Only record if we have valid text or valid coordinates
                if (text.isNotEmpty() || (cx != 0 || cy != 0)) {
                    val map = mapOf(
                        "type" to "click",
                        "text" to text,
                        "x" to cx,
                        "y" to cy
                    )
                    listener(map)
                }
                node?.recycle()
            }
            AccessibilityEvent.TYPE_VIEW_SCROLLED -> {
                val map = mapOf("type" to "scroll")
                listener(map)
            }
        }
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        runCatching { unregisterReceiver(screenReceiver) }
        rest.removeCallbacks(settle)
        HesTriggers.stop(applicationContext)
        guard?.stop()
        guard = null
        alerts.stop()
        super.onDestroy()
        instance = null
    }

    // ─── Screen Reading ──────────────────────────────────────────

    /** Dump the current screen as a flat list of UI elements */
    fun dumpScreen(): List<Map<String, Any?>> {
        val nodes = mutableListOf<Map<String, Any?>>()
        val allWindows = windows
        if (allWindows == null || allWindows.isEmpty()) {
            val root = rootInActiveWindow ?: return emptyList()
            if (seeSelf || root.packageName?.toString() != ownPackageName) {
                traverseNode(root, nodes, 0)
            }
            root.recycle()
            return nodes
        }
        
        for (window in allWindows) {
            val root = window.root ?: continue
            if (hidden(window, root)) {
                root.recycle()
                continue
            }
            traverseNode(root, nodes, 0)
            root.recycle()
        }
        return nodes
    }

    private fun traverseNode(
        node: AccessibilityNodeInfo,
        nodes: MutableList<Map<String, Any?>>,
        depth: Int
    ) {
        val rect = Rect()
        node.getBoundsInScreen(rect)

        val text = HesVault.mask(node.text?.toString() ?: "")
        val contentDesc = HesVault.mask(node.contentDescription?.toString() ?: "")
        val className = node.className?.toString() ?: ""
        val viewId = node.viewIdResourceName ?: ""

        // Filter out completely hidden or zero-size nodes (like scrolled-out WebView elements)
        val isZeroSize = rect.width() <= 0 || rect.height() <= 0
        if (!node.isVisibleToUser || isZeroSize) {
            for (i in 0 until node.childCount) {
                val child = node.getChild(i) ?: continue
                traverseNode(child, nodes, depth + 1)
                child.recycle()
            }
            return
        }

        // Only include nodes that have text/description or are interactive
        if (text.isNotEmpty() || contentDesc.isNotEmpty() ||
            node.isClickable || node.isEditable || node.isScrollable
        ) {
            nodes.add(
                mapOf(
                    "index" to nodes.size,
                    "text" to text,
                    "contentDescription" to contentDesc,
                    "className" to className.substringAfterLast('.'),
                    "viewId" to viewId,
                    "isClickable" to node.isClickable,
                    "isEditable" to node.isEditable,
                    "isScrollable" to node.isScrollable,
                    "isCheckable" to node.isCheckable,
                    "isChecked" to node.isChecked,
                    "isFocused" to node.isFocused,
                    "bounds" to mapOf(
                        "left" to rect.left,
                        "top" to rect.top,
                        "right" to rect.right,
                        "bottom" to rect.bottom
                    ),
                    "depth" to depth
                )
            )
        }

        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            traverseNode(child, nodes, depth + 1)
            child.recycle()
        }
    }

    /** The words of the app in front, as the app itself gives them: exact, and without the status bar. Never a password. */
    fun appWords(): List<String> {
        val root = rootInActiveWindow ?: return emptyList()
        if (root.packageName?.toString() == ownPackageName) return emptyList()
        val out = LinkedHashSet<String>()
        fun walk(n: AccessibilityNodeInfo, depth: Int) {
            if (depth > 40 || out.size >= 150) return
            if (n.isVisibleToUser && !n.isPassword) {
                val t = (n.text ?: n.contentDescription)?.toString()?.trim().orEmpty()
                if (t.isNotEmpty()) out.add(HesVault.mask(t).take(300))
            }
            for (i in 0 until n.childCount) n.getChild(i)?.let { walk(it, depth + 1) }
        }
        walk(root, 0)
        return out.toList()
    }

    /** Capture screenshot as Base64 string */
    @RequiresApi(Build.VERSION_CODES.R)
    fun takeScreenshot(callback: (String?) -> Unit) {
        if (HesVault.hot()) return callback(null) // a secret from the vault is probably on the screen
        takeScreenshot(
            Display.DEFAULT_DISPLAY,
            mainExecutor,
            object : TakeScreenshotCallback {
                override fun onSuccess(screenshotResult: ScreenshotResult) {
                    val hardwareBuffer = screenshotResult.hardwareBuffer
                    val bitmap = Bitmap.wrapHardwareBuffer(hardwareBuffer, screenshotResult.colorSpace)
                        ?.copy(Bitmap.Config.ARGB_8888, false)
                    
                    hardwareBuffer.close()

                    if (bitmap != null) {
                        // Compress to lower quality JPEG to save bytes for the API
                        val byteArrayOutputStream = ByteArrayOutputStream()
                        bitmap.compress(Bitmap.CompressFormat.JPEG, 60, byteArrayOutputStream)
                        val byteArray = byteArrayOutputStream.toByteArray()
                        val base64String = Base64.encodeToString(byteArray, Base64.NO_WRAP)
                        callback(base64String)
                    } else {
                        callback(null)
                    }
                }

                override fun onFailure(errorCode: Int) {
                    callback(null)
                }
            }
        )
    }

    // ─── Actions ─────────────────────────────────────────────────

    /** Find and click a node by its text content */
    fun clickByText(targetText: String): Boolean {
        for (window in windows) {
            val root = window.root ?: continue
            if (hidden(window, root)) {
                root.recycle()
                continue
            }
            // Prefer an actual suggestion/button over an editable search field
            // that contains the same query. Editables remain the final fallback
            // so the agent can still focus a search box by its label.
            val result = findAndClickNode(root, targetText, true, true)
                || findAndClickNode(root, targetText, false, true)
                || findAndClickNode(root, targetText, true, false)
                || findAndClickNode(root, targetText, false, false)
            root.recycle()
            if (result) return true
        }
        return false
    }

    private fun findAndClickNode(
        node: AccessibilityNodeInfo,
        targetText: String,
        exactOnly: Boolean,
        skipEditable: Boolean
    ): Boolean {
        val text = node.text?.toString() ?: ""
        val desc = node.contentDescription?.toString() ?: ""

        val exactMatch = text.equals(targetText, ignoreCase = true)
            || desc.equals(targetText, ignoreCase = true)
        val containsMatch = text.contains(targetText, ignoreCase = true)
            || desc.contains(targetText, ignoreCase = true)
        val matches = if (exactOnly) exactMatch else containsMatch

        if (matches && (!skipEditable || !node.isEditable) && clickNodeOrParent(node)) {
            return true
        }

        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            if (findAndClickNode(child, targetText, exactOnly, skipEditable)) {
                child.recycle()
                return true
            }
            child.recycle()
        }
        return false
    }

    private fun clickNodeOrParent(node: AccessibilityNodeInfo): Boolean {
        var clickTarget: AccessibilityNodeInfo? = node
        while (clickTarget != null && !clickTarget.isClickable) {
            clickTarget = clickTarget.parent
        }
        if (clickTarget?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true) {
            return true
        }

        val rect = Rect()
        node.getBoundsInScreen(rect)
        return !rect.isEmpty && clickAtCoordinates(
            rect.centerX().toFloat(),
            rect.centerY().toFloat()
        )
    }

    /** Click at specific coordinates using gesture */
    fun clickAtCoordinates(x: Float, y: Float): Boolean {
        val path = Path()
        path.moveTo(x, y)
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, HesStopButton.makeRoom(x, y), 100))
            .build()
        return dispatchGesture(gesture, null, null)
    }

    fun typeText(text: String, fieldHint: String? = null): Boolean {
        for (window in windows) {
            val root = window.root ?: continue
            if (hidden(window, root)) {
                root.recycle()
                continue
            }

            var editNode = findEditableNode(root, fieldHint)
            if (editNode == null && !fieldHint.isNullOrEmpty()) {
                editNode = findEditableNode(root, null)
            }

            if (editNode != null) {
                editNode.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
                val args = Bundle()
                args.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
                val success = editNode.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
                root.recycle()
                return success
            }
            root.recycle()
        }
        return false
    }

    /** Submit the focused field through the IME, with keyboard-aware fallbacks. */
    fun pressEnter(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            for (window in windows) {
                val root = window.root ?: continue
                if (hidden(window, root)) {
                    root.recycle()
                    continue
                }
                val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                val submitted = focused?.performAction(
                    AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id
                ) == true
                focused?.recycle()
                root.recycle()
                if (submitted) return true
            }
        }

        for (window in windows) {
            val root = window.root ?: continue
            val actionNode = findKeyboardActionNode(root)
            val submitted = actionNode != null && clickNodeOrParent(actionNode)
            actionNode?.recycle()
            root.recycle()
            if (submitted) return true
        }

        // Tap inside the actual IME window, avoiding the navigation bar.
        for (window in windows) {
            if (window.type != AccessibilityWindowInfo.TYPE_INPUT_METHOD) continue
            val bounds = Rect()
            window.getBoundsInScreen(bounds)
            if (!bounds.isEmpty) {
                val x = bounds.right - (bounds.width() * 0.10f)
                val y = bounds.bottom - (bounds.height() * 0.14f)
                return clickAtCoordinates(x, y)
            }
        }
        return false
    }

    private fun findKeyboardActionNode(node: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        val label = (node.text?.toString().orEmpty().ifEmpty {
            node.contentDescription?.toString().orEmpty()
        }).trim().lowercase()
        val actionLabels = setOf("search", "enter", "go", "done", "send", "next")
        if (node.isClickable && (label in actionLabels || label.endsWith(" search"))) {
            return AccessibilityNodeInfo.obtain(node)
        }

        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            val found = findKeyboardActionNode(child)
            child.recycle()
            if (found != null) return found
        }
        return null
    }

    private fun findEditableNode(
        node: AccessibilityNodeInfo,
        hint: String?
    ): AccessibilityNodeInfo? {
        if (node.isEditable) {
            if (hint == null) return node
            val text = node.text?.toString() ?: ""
            val desc = node.contentDescription?.toString() ?: ""
            val hintText = node.hintText?.toString() ?: ""
            if (text.contains(hint, ignoreCase = true) ||
                desc.contains(hint, ignoreCase = true) ||
                hintText.contains(hint, ignoreCase = true)
            ) {
                return node
            }
            // If no hint match but this is the first editable, return it
            if (hint.isNullOrEmpty()) return node
        }

        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            val found = findEditableNode(child, hint)
            if (found != null) return found
            child.recycle()
        }
        return null
    }

    /** Scroll forward on the first scrollable element, or a specific one by text */
    fun scroll(direction: String, targetText: String? = null): Boolean {
        for (window in windows) {
            val root = window.root ?: continue
            if (hidden(window, root)) {
                root.recycle()
                continue
            }
            val scrollNode = findScrollableNode(root, targetText)
            if (scrollNode != null) {
                val action = when (direction.lowercase()) {
                    "down", "forward" -> AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
                    "up", "backward" -> AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD
                    else -> AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
                }
                val success = scrollNode.performAction(action)
                root.recycle()
                return success
            }
            root.recycle()
        }
        return false
    }

    private fun findScrollableNode(
        node: AccessibilityNodeInfo,
        targetText: String?
    ): AccessibilityNodeInfo? {
        if (node.isScrollable) {
            if (targetText == null) return node
            val text = node.text?.toString() ?: ""
            val desc = node.contentDescription?.toString() ?: ""
            if (text.contains(targetText, ignoreCase = true) ||
                desc.contains(targetText, ignoreCase = true)
            ) {
                return node
            }
        }
        for (i in 0 until node.childCount) {
            val child = node.getChild(i) ?: continue
            val found = findScrollableNode(child, targetText)
            if (found != null) return found
            child.recycle()
        }
        return null
    }

    /** Press the global back button */
    fun pressBack(): Boolean {
        return performGlobalAction(GLOBAL_ACTION_BACK)
    }

    /** Press the global home button */
    fun pressHome(): Boolean {
        return performGlobalAction(GLOBAL_ACTION_HOME)
    }

    /** Open recent apps */
    fun openRecents(): Boolean {
        return performGlobalAction(GLOBAL_ACTION_RECENTS)
    }

    /** Open notifications */
    fun openNotifications(): Boolean {
        return performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)
    }

    /** Swipe gesture */
    fun swipe(startX: Float, startY: Float, endX: Float, endY: Float, durationMs: Long = 300): Boolean {
        val path = Path()
        path.moveTo(startX, startY)
        path.lineTo(endX, endY)
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, HesStopButton.makeRoom(startX, startY), durationMs))
            .build()
        return dispatchGesture(gesture, null, null)
    }

    /** Long press at coordinates */
    fun longPressAt(x: Float, y: Float): Boolean {
        val path = Path()
        path.moveTo(x, y)
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, HesStopButton.makeRoom(x, y), 1000))
            .build()
        return dispatchGesture(gesture, null, null)
    }

    // ─── Safety gate helpers (Assimilis Mobile) ──────────────────

    /** Text, description and id of the deepest visible node under (x, y) and of its clickable ancestor. */
    fun labelAt(x: Float, y: Float): String {
        val parts = mutableListOf<String>()
        for (window in windows) {
            val root = window.root ?: continue
            if (hidden(window, root)) { root.recycle(); continue }
            var node: AccessibilityNodeInfo? = deepestAt(root, x.toInt(), y.toInt())
            var hops = 0
            while (node != null && hops < 4) {
                node.text?.toString()?.let { if (it.isNotBlank()) parts.add(it) }
                node.contentDescription?.toString()?.let { if (it.isNotBlank()) parts.add(it) }
                node.viewIdResourceName?.substringAfterLast('/')?.let { if (it.isNotBlank()) parts.add(it.replace('_', ' ')) }
                if (node.isClickable) break
                node = node.parent
                hops++
            }
            root.recycle()
            if (parts.isNotEmpty()) break
        }
        return HesVault.mask(parts.joinToString(" | "))
    }

    /** Types into the field at (x, y), for the vault. Only a real text field. */
    fun fillAt(x: Int, y: Int, value: String): Boolean {
        for (window in windows) {
            val root = window.root ?: continue
            if (root.packageName?.toString() == ownPackageName) continue
            var n: AccessibilityNodeInfo? = deepestAt(root, x, y)
            var hops = 0
            while (n != null && !n.isEditable && hops++ < 3) n = n.parent
            if (n == null || !n.isEditable) continue
            n.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
            return n.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, value) })
        }
        return false
    }

    fun isWeb(pkg: String) = isBrowser(pkg)

    private fun deepestAt(node: AccessibilityNodeInfo, x: Int, y: Int): AccessibilityNodeInfo? {
        val r = Rect()
        node.getBoundsInScreen(r)
        if (!r.contains(x, y) || !node.isVisibleToUser) return null
        for (i in node.childCount - 1 downTo 0) {
            val child = node.getChild(i) ?: continue
            val hit = deepestAt(child, x, y)
            if (hit != null) return hit
        }
        return node
    }

    /** True if the field typeText would write into is a password field. */
    fun targetIsPassword(fieldHint: String?): Boolean {
        for (window in windows) {
            val root = window.root ?: continue
            if (hidden(window, root)) { root.recycle(); continue }
            val node = findEditableNode(root, fieldHint) ?: findEditableNode(root, null)
            if (node != null) return node.isPassword
        }
        return false
    }

    /** Why pressing Enter now is risky, or null when the focused field is a search/URL box. */
    fun enterRisk(): String? {
        for (window in windows) {
            val root = window.root ?: continue
            if (hidden(window, root)) { root.recycle(); continue }
            val f = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: continue
            val label = listOfNotNull(
                f.hintText?.toString(), f.contentDescription?.toString(), f.viewIdResourceName
            ).joinToString(" ").lowercase()
            if (Regex("search|url|address|query|find").containsMatchIn(label)) return null
            return "Pressing Enter may send or submit what was typed."
        }
        return "Pressing Enter may send or submit what was typed."
    }

    /** Get the currently focused app's package name */
    fun getCurrentPackage(): String? {
        var ownApplicationSeen = false
        var fallbackApplication: String? = null

        for (window in windows) {
            val root = window.root ?: continue
            val pkg = root.packageName?.toString()
            root.recycle()

            if (pkg == null || window.type != AccessibilityWindowInfo.TYPE_APPLICATION) {
                continue
            }

            // An active Assimilis Mobile application window is the main Flutter app.
            // Return it so TaskExecutor can press Home before taking its first dump.
            // The floating overlay is a system overlay, not an application window.
            if (window.isActive || window.isFocused) {
                return pkg
            }

            if (pkg == ownPackageName) {
                ownApplicationSeen = true
            } else if (fallbackApplication == null) {
                fallbackApplication = pkg
            }
        }

        return fallbackApplication ?: if (ownApplicationSeen) ownPackageName else null
    }
}
