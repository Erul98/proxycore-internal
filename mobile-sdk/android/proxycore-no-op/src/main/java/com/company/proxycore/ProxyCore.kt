package com.company.proxycore

import android.app.Application
import okhttp3.Interceptor

/**
 * Release no-op stub for ProxyCore with identical public API signatures and zero overhead.
 */
@Suppress("UNUSED_PARAMETER")
object ProxyCore {
    @JvmStatic
    @JvmOverloads
    fun init(
        context: Application,
        appName: String? = null,
        appVersion: String? = null,
        enableFloatingBubble: Boolean = true
    ) {
        // No-op in release builds.
    }

    @JvmStatic
    fun interceptor(): Interceptor = ProxyCoreInterceptor()

    @JvmStatic
    fun networkInterceptor(): Interceptor = ProxyCoreNetworkInterceptor()

    @JvmStatic
    fun connectManually(wsUrl: String) {
        // No-op in release builds.
    }

    @JvmStatic
    fun unpair() {
        // No-op in release builds.
    }

    @JvmStatic
    fun isPaired(): Boolean = false

    @JvmStatic
    fun shutdown() {
        // No-op in release builds.
    }

    @JvmStatic
    fun getCapturedFlows(): List<TrafficFlow> = emptyList()

    @JvmStatic
    fun clearCapturedFlows() {
        // No-op in release builds.
    }

    @JvmStatic
    fun sendFlowToDesktop(flow: TrafficFlow) {
        // No-op in release builds.
    }

    @JvmStatic
    fun connectionStatus(): String = "Disabled (Release)"
}
