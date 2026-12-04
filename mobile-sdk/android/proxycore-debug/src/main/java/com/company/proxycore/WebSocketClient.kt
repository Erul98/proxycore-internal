package com.company.proxycore

import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import kotlin.math.min
import kotlin.math.pow

/**
 * OkHttp WebSocket client for `/ws/sdk-ingest` with Exponential Backoff (1s -> 10s) and offline queue.
 *
 * Nothing but the pairing handshake ([HubPairing]) goes over the socket until the Hub has proven it
 * holds the pairing key: no DEVICE_HELLO, no flows, no heartbeats.
 */
internal class WebSocketClient(
    private val deviceProvider: () -> DeviceInfo,
    private val pairingKeyProvider: () -> String?,
    private val onRulesReceived: (List<MapLocalRule>) -> Unit
) {
    companion object {
        private const val MAX_QUEUE_SIZE = 200
    }

    private val client = OkHttpClient.Builder()
        .pingInterval(25, TimeUnit.SECONDS)
        .build()

    private val scheduler = Executors.newSingleThreadScheduledExecutor()
    private val lock = Any()
    private val offlineQueue = ArrayDeque<TrafficFlow>()

    private var webSocket: WebSocket? = null
    private var targetUrl: String? = null
    private var connected = false
    private var manuallyClosed = false
    private var reconnectAttempt = 0
    private var heartbeatFuture: ScheduledFuture<*>? = null
    private var clientNonce: String? = null
    private var pairingKey: String? = null
    private var unpaired = false
    private var pairingFailure: String? = null

    fun statusDescription(): String = synchronized(lock) {
        when {
            pairingFailure != null -> "Pairing failed ($pairingFailure): scan the Hub QR code again"
            unpaired -> "Not paired: scan the Hub QR code"
            connected && targetUrl != null -> "Connected ($targetUrl)"
            targetUrl != null -> "Reconnecting..."
            else -> "Searching LAN (_proxycore._tcp)..."
        }
    }

    fun connect(wsUrl: String) {
        val shouldOpen = synchronized(lock) {
            if (targetUrl == wsUrl && connected) {
                false
            } else {
                targetUrl = wsUrl
                manuallyClosed = false
                pairingFailure = null
                true
            }
        }
        if (shouldOpen) {
            openSocket(wsUrl)
        }
    }

    fun disconnect() {
        val (ws, hb) = synchronized(lock) {
            manuallyClosed = true
            connected = false
            val currentWs = webSocket
            val currentHb = heartbeatFuture
            webSocket = null
            heartbeatFuture = null
            currentWs to currentHb
        }
        hb?.cancel(true)
        ws?.close(1000, "shutdown")
    }

    fun sendFlow(flow: TrafficFlow) {
        sendFlowEvent(ProxyCoreEventType.FLOW_CAPTURED, flow)
    }

    fun sendHandoff(flow: TrafficFlow) {
        sendFlowEvent(ProxyCoreEventType.HANDOFF_FOCUS, flow)
    }

    private fun sendFlowEvent(eventType: String, flow: TrafficFlow) {
        val activeWs = synchronized(lock) {
            if (!connected || webSocket == null) {
                if (offlineQueue.size >= MAX_QUEUE_SIZE) {
                    offlineQueue.removeFirst()
                }
                offlineQueue.addLast(flow)
                null
            } else {
                webSocket
            }
        }
        activeWs?.let { sendEnvelope(it, eventType, flow.toJson()) }
    }

    private fun openSocket(wsUrl: String) {
        val key = pairingKeyProvider()
        val nonce = HubPairing.makeNonce()
        val oldWs = synchronized(lock) {
            val prev = webSocket
            webSocket = null
            connected = false
            unpaired = key == null
            clientNonce = nonce
            pairingKey = key
            prev
        }
        oldWs?.cancel()
        // Without a pairing key there is no Hub we may talk to; wait for a QR scan.
        if (key == null) return

        val request = Request.Builder().url(HubPairing.handshakeUrl(wsUrl, nonce)).build()
        val socket = client.newWebSocket(request, object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                handleInbound(webSocket, text)
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                webSocket.close(1000, null)
                if (reason.contains("pairing", ignoreCase = true)) {
                    // The Hub refused our proof: retrying with the same key cannot succeed.
                    rejectPairing(webSocket, "Hub refused this device")
                    return
                }
                scheduleReconnect(webSocket)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                scheduleReconnect(webSocket)
            }
        })

        synchronized(lock) {
            webSocket = socket
        }
    }

    private fun handleInbound(socket: WebSocket, text: String) {
        runCatching {
            val envelope = JSONObject(text)
            val msgType = envelope.optString("type")
            if (msgType == ProxyCoreEventType.AUTH_CHALLENGE) {
                handleAuthChallenge(socket, envelope.optJSONObject("payload"))
                return
            }
            // Ignore everything else until the Hub has been verified.
            val verified = synchronized(lock) { webSocket === socket && connected }
            if (!verified) return
            if (msgType == ProxyCoreEventType.SYNC_RULES || msgType == ProxyCoreEventType.ALIAS_RULES_SYNC) {
                val payload = envelope.optJSONObject("payload")
                val rulesArray = payload?.optJSONArray("rules")
                onRulesReceived(MapLocalRule.fromJsonArray(rulesArray))
            }
        }
    }

    private fun handleAuthChallenge(socket: WebSocket, payload: JSONObject?) {
        val (key, nonce) = synchronized(lock) {
            if (webSocket !== socket || connected) return
            val k = pairingKey ?: return
            val n = clientNonce ?: return
            k to n
        }
        val hubNonce = payload?.optString("hubNonce").orEmpty()
        val hubProof = payload?.optString("hubProof").orEmpty()
        val expected = HubPairing.hubProof(key, nonce, hubNonce)
        if (hubNonce.isEmpty() || !HubPairing.proofsMatch(expected, hubProof)) {
            rejectPairing(socket, "Hub key mismatch")
            return
        }

        val response = JSONObject().put("sdkProof", HubPairing.sdkProof(key, nonce, hubNonce))
        sendEnvelope(socket, ProxyCoreEventType.AUTH_RESPONSE, response)

        val queued = synchronized(lock) {
            if (webSocket !== socket || manuallyClosed) return
            connected = true
            reconnectAttempt = 0
            val copy = offlineQueue.toList()
            offlineQueue.clear()
            copy
        }
        // DEVICE_HELLO only goes to a Hub that proved it holds the pairing key.
        sendEnvelope(socket, ProxyCoreEventType.DEVICE_HELLO, deviceProvider().toJson())
        for (flow in queued) {
            sendEnvelope(socket, ProxyCoreEventType.FLOW_CAPTURED, flow.toJson())
        }
        startHeartbeat(socket)
    }

    /** Stops talking to this Hub without reconnecting: it does not hold our pairing key. */
    private fun rejectPairing(socket: WebSocket, reason: String) {
        val hb = synchronized(lock) {
            if (webSocket !== socket) return
            manuallyClosed = true
            connected = false
            webSocket = null
            pairingFailure = reason
            val current = heartbeatFuture
            heartbeatFuture = null
            current
        }
        hb?.cancel(true)
        socket.close(1008, "pairing rejected")
    }

    private fun startHeartbeat(socket: WebSocket) {
        val newFuture = scheduler.scheduleAtFixedRate({
            val devId = deviceProvider().id
            val payload = JSONObject().put("deviceId", devId)
            sendEnvelope(socket, ProxyCoreEventType.HEARTBEAT, payload)
        }, 15, 15, TimeUnit.SECONDS)

        val oldFuture = synchronized(lock) {
            val prev = heartbeatFuture
            heartbeatFuture = newFuture
            prev
        }
        oldFuture?.cancel(true)
    }

    private fun scheduleReconnect(failedWs: WebSocket) {
        val (shouldRetry, url, delaySec, hb) = synchronized(lock) {
            if (webSocket !== failedWs) {
                return
            }
            connected = false
            webSocket = null
            val currentHb = heartbeatFuture
            heartbeatFuture = null
            if (manuallyClosed || targetUrl == null) {
                return@synchronized Quad(false, null, 0L, currentHb)
            }
            val delay = min(2.0.pow(reconnectAttempt.toDouble()).toLong(), 10L)
            reconnectAttempt += 1
            Quad(true, targetUrl, delay, currentHb)
        }
        hb?.cancel(true)

        if (shouldRetry && url != null) {
            scheduler.schedule({
                val cancelled = synchronized(lock) { manuallyClosed }
                if (!cancelled) {
                    openSocket(url)
                }
            }, delaySec, TimeUnit.SECONDS)
        }
    }

    private fun sendEnvelope(socket: WebSocket, type: String, payload: JSONObject) {
        val msg = WSEnvelope(type = type, payload = payload).toJson()
        socket.send(msg.toString())
    }

    private data class Quad(
        val retry: Boolean,
        val url: String?,
        val delaySec: Long,
        val hb: ScheduledFuture<*>?
    )
}
