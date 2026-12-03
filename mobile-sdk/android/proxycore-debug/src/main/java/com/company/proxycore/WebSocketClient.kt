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
 */
internal class WebSocketClient(
    private val deviceProvider: () -> DeviceInfo,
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

    fun statusDescription(): String = synchronized(lock) {
        when {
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
        val oldWs = synchronized(lock) {
            val prev = webSocket
            webSocket = null
            prev
        }
        oldWs?.cancel()

        val request = Request.Builder().url(wsUrl).build()
        val socket = client.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                val queued = synchronized(lock) {
                    this@WebSocketClient.webSocket = webSocket
                    connected = true
                    reconnectAttempt = 0
                    val copy = offlineQueue.toList()
                    offlineQueue.clear()
                    copy
                }

                sendEnvelope(webSocket, ProxyCoreEventType.DEVICE_HELLO, deviceProvider().toJson())
                for (flow in queued) {
                    sendEnvelope(webSocket, ProxyCoreEventType.FLOW_CAPTURED, flow.toJson())
                }
                startHeartbeat(webSocket)
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                handleInbound(text)
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                webSocket.close(1000, null)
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

    private fun handleInbound(text: String) {
        runCatching {
            val envelope = JSONObject(text)
            val msgType = envelope.optString("type")
            if (msgType == ProxyCoreEventType.SYNC_RULES || msgType == ProxyCoreEventType.ALIAS_RULES_SYNC) {
                val payload = envelope.optJSONObject("payload")
                val rulesArray = payload?.optJSONArray("rules")
                onRulesReceived(MapLocalRule.fromJsonArray(rulesArray))
            }
        }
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
