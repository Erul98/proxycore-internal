package com.company.proxycore

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import java.nio.charset.StandardCharsets

/**
 * Discovers the ProxyCore Desktop Hub via Android NsdManager (`_proxycore._tcp.`),
 * and supports manual QR fallback connection.
 */
internal class DesktopDiscovery(
    context: Context,
    private val onHubDiscovered: (String) -> Unit
) {
    companion object {
        private const val SERVICE_TYPE = "_proxycore._tcp."
        private const val DEFAULT_WS_PORT = 8081
    }

    private val nsdManager = context.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private val wifiManager = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
    private var multicastLock: WifiManager.MulticastLock? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null

    fun start() {
        val manager = nsdManager ?: return
        runCatching {
            multicastLock = wifiManager?.createMulticastLock("ProxyCoreMDNS")?.apply {
                setReferenceCounted(true)
                acquire()
            }
        }

        val listener = object : NsdManager.DiscoveryListener {
            override fun onStartDiscoveryFailed(serviceType: String?, errorCode: Int) {}
            override fun onStopDiscoveryFailed(serviceType: String?, errorCode: Int) {}
            override fun onDiscoveryStarted(serviceType: String?) {}
            override fun onDiscoveryStopped(serviceType: String?) {}
            override fun onServiceLost(serviceInfo: NsdServiceInfo?) {}

            override fun onServiceFound(serviceInfo: NsdServiceInfo?) {
                val info = serviceInfo ?: return
                resolveService(manager, info)
            }
        }
        discoveryListener = listener
        runCatching {
            manager.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        }
    }

    fun connectManually(wsUrl: String) {
        stop()
        onHubDiscovered(wsUrl)
    }

    @Suppress("DEPRECATION")
    private fun resolveService(manager: NsdManager, info: NsdServiceInfo) {
        runCatching {
            manager.resolveService(info, object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo?, errorCode: Int) {}

                override fun onServiceResolved(resolved: NsdServiceInfo?) {
                    val service = resolved ?: return
                    val host = service.host?.hostAddress ?: return
                    val txtPort = service.attributes["ws_port"]?.let {
                        String(it, StandardCharsets.UTF_8).toIntOrNull()
                    }
                    val port = txtPort ?: if (service.port > 0) service.port else DEFAULT_WS_PORT
                    onHubDiscovered("ws://$host:$port/ws/sdk-ingest")
                }
            })
        }
    }

    fun stop() {
        discoveryListener?.let { listener ->
            runCatching { nsdManager?.stopServiceDiscovery(listener) }
        }
        discoveryListener = null
        runCatching {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        }
        multicastLock = null
    }
}
