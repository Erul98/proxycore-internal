package com.company.proxycore

import android.app.Activity
import android.app.Application
import android.content.Context
import android.os.Build
import android.os.Bundle
import com.company.proxycore.ui.FloatingBubble
import okhttp3.Interceptor
import java.lang.ref.WeakReference
import java.util.Collections
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList

object ProxyCore {
    private const val MAX_LOCAL_FLOWS = 200
    private const val PREFS_NAME = "proxycore_sdk"
    private const val PAIRING_KEY_PREF = "pairing_key"

    private val lock = Any()
    private val localFlows = ArrayList<TrafficFlow>()
    private val rules = CopyOnWriteArrayList<MapLocalRule>()
    private val flowListeners = CopyOnWriteArrayList<(List<TrafficFlow>) -> Unit>()

    @Volatile
    private var initialized = false

    @Volatile
    private var deviceInfo: DeviceInfo? = null

    private var discovery: DesktopDiscovery? = null
    private var wsClient: WebSocketClient? = null
    private var bubbleController: FloatingBubble? = null
    private var currentActivityRef: WeakReference<Activity>? = null
    private var appContext: Context? = null

    @JvmStatic
    @JvmOverloads
    fun init(
        context: Application,
        appName: String? = null,
        appVersion: String? = null,
        enableFloatingBubble: Boolean = true
    ) {
        synchronized(lock) {
            if (initialized) return
            initialized = true

            val info = buildDeviceInfo(context, appName, appVersion)
            deviceInfo = info
            appContext = context.applicationContext

            val client = WebSocketClient(
                deviceProvider = { deviceInfo ?: info },
                pairingKeyProvider = { storedPairingKey() },
                onRulesReceived = { newRules -> replaceRules(newRules) }
            )
            wsClient = client

            val mdns = DesktopDiscovery(context) { wsUrl ->
                client.connect(wsUrl)
            }
            discovery = mdns
            mdns.start()

            if (enableFloatingBubble) {
                val bubble = FloatingBubble()
                bubbleController = bubble
                registerActivityLifecycle(context, bubble)
            }
        }
    }

    /** Application interceptor: Map Local + flow capture. Add with `addInterceptor`. */
    @JvmStatic
    fun interceptor(): Interceptor = ProxyCoreInterceptor()

    /**
     * Optional network interceptor that makes captured request headers match the wire
     * (adds `Cookie` from the CookieJar and headers set by later interceptors, e.g. `Authorization`).
     * Add with `addNetworkInterceptor`, alongside [interceptor].
     */
    @JvmStatic
    fun networkInterceptor(): Interceptor = ProxyCoreNetworkInterceptor()

    /**
     * Connects to a Hub URL. A `pk` query item (the pairing key in the Desktop QR code) is stored and
     * stripped: it is never sent to the Hub.
     */
    @JvmStatic
    fun connectManually(wsUrl: String) {
        val trimmed = wsUrl.trim()
        if (trimmed.isEmpty()) return
        val (url, key) = HubPairing.extractKey(trimmed)
        if (key != null) {
            prefs()?.edit()?.putString(PAIRING_KEY_PREF, key)?.apply()
        }
        discovery?.connectManually(url) ?: wsClient?.connect(url)
    }

    /** Forgets the stored pairing key; the SDK stops streaming until a Hub QR code is scanned again. */
    @JvmStatic
    fun unpair() {
        prefs()?.edit()?.remove(PAIRING_KEY_PREF)?.apply()
        wsClient?.disconnect()
    }

    @JvmStatic
    fun isPaired(): Boolean = storedPairingKey() != null

    private fun prefs() = appContext?.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private fun storedPairingKey(): String? =
        prefs()?.getString(PAIRING_KEY_PREF, null)?.takeIf { it.isNotEmpty() }

    @JvmStatic
    fun shutdown() {
        synchronized(lock) {
            initialized = false
            discovery?.stop()
            discovery = null
            wsClient?.disconnect()
            wsClient = null
            currentActivityRef?.get()?.let { bubbleController?.detach(it) }
            bubbleController = null
        }
    }

    @JvmStatic
    fun getCapturedFlows(): List<TrafficFlow> = synchronized(lock) {
        Collections.unmodifiableList(ArrayList(localFlows))
    }

    @JvmStatic
    fun clearCapturedFlows() {
        val snapshot = synchronized(lock) {
            localFlows.clear()
            emptyList<TrafficFlow>()
        }
        flowListeners.forEach { it(snapshot) }
    }

    @JvmStatic
    fun sendFlowToDesktop(flow: TrafficFlow) {
        wsClient?.sendHandoff(flow)
    }

    @JvmStatic
    fun connectionStatus(): String = wsClient?.statusDescription() ?: "Disconnected"

    internal fun addFlowListener(listener: (List<TrafficFlow>) -> Unit) {
        flowListeners.add(listener)
        listener(getCapturedFlows())
    }

    internal fun removeFlowListener(listener: (List<TrafficFlow>) -> Unit) {
        flowListeners.remove(listener)
    }

    internal fun currentDeviceInfo(): DeviceInfo? = deviceInfo

    internal fun recordFlow(flow: TrafficFlow) {
        val snapshot = synchronized(lock) {
            localFlows.add(flow)
            if (localFlows.size > MAX_LOCAL_FLOWS) {
                localFlows.removeAt(0)
            }
            ArrayList(localFlows)
        }
        wsClient?.sendFlow(flow)
        flowListeners.forEach { it(snapshot) }
    }

    internal fun replaceRules(newRules: List<MapLocalRule>) {
        rules.clear()
        rules.addAll(newRules)
    }

    internal fun matchRule(method: String, url: String): MapLocalRule? {
        for (rule in rules) {
            if (rule.matches(method, url)) {
                return rule
            }
        }
        return null
    }

    private fun registerActivityLifecycle(app: Application, bubble: FloatingBubble) {
        app.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            override fun onActivityResumed(activity: Activity) {
                currentActivityRef = WeakReference(activity)
                bubble.attach(activity)
            }

            override fun onActivityPaused(activity: Activity) {
                bubble.detach(activity)
            }

            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
            override fun onActivityStarted(activity: Activity) {}
            override fun onActivityStopped(activity: Activity) {}
            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
            override fun onActivityDestroyed(activity: Activity) {}
        })
    }

    private fun buildDeviceInfo(context: Context, appName: String?, appVersion: String?): DeviceInfo {
        val pm = context.packageManager
        val pkgName = context.packageName
        val resolvedAppName = appName ?: runCatching {
            val appInfo = pm.getApplicationInfo(pkgName, 0)
            pm.getApplicationLabel(appInfo).toString()
        }.getOrDefault(pkgName)

        val resolvedVersion = appVersion ?: runCatching {
            val pkgInfo = pm.getPackageInfo(pkgName, 0)
            pkgInfo.versionName ?: "1.0"
        }.getOrDefault("1.0")

        val prefs = context.getSharedPreferences("proxycore_sdk", Context.MODE_PRIVATE)
        val stableId = prefs.getString("device_id", null) ?: run {
            val generated = UUID.randomUUID().toString()
            prefs.edit().putString("device_id", generated).apply()
            generated
        }

        val releaseVer = Build.VERSION.RELEASE ?: Build.VERSION.SDK_INT.toString()
        return DeviceInfo(
            id = stableId,
            name = "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
            platform = "android",
            osVersion = "Android $releaseVer",
            appName = resolvedAppName,
            appVersion = resolvedVersion,
            connectedAt = System.currentTimeMillis()
        )
    }
}
