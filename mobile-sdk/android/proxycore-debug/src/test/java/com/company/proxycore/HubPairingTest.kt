package com.company.proxycore

import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit

class HubPairingTest {

    private lateinit var server: MockWebServer
    private val received = CopyOnWriteArrayList<String>()

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    @Test
    fun proofsMatchSharedVectors() {
        // Same vectors as engine/internal/hub/pairing_test.go and ProxyCoreKit tests.
        val key = "0123456789abcdef0123456789abcdef"
        assertEquals(
            "8ffc9e33c868e8d298b7a638f0890aeeb0e5502a54a9ad59b11b9bd3572bfe07",
            HubPairing.hubProof(key, "cnonce-1", "hnonce-1")
        )
        assertEquals(
            "b1b3fa5379d5f6476fa6bbaa8a94c492f14805888436928a721a474c2f785d9d",
            HubPairing.sdkProof(key, "cnonce-1", "hnonce-1")
        )
    }

    @Test
    fun pairingKeyIsExtractedAndNeverDialed() {
        val (url, key) = HubPairing.extractKey("ws://10.0.0.2:8081/ws/sdk-ingest?pk=k-abc")
        assertEquals("ws://10.0.0.2:8081/ws/sdk-ingest", url)
        assertEquals("k-abc", key)
        assertNull(HubPairing.extractKey("ws://10.0.0.2:8081/ws/sdk-ingest").second)
        assertEquals(
            "ws://h:8081/ws/sdk-ingest?cnonce=n1",
            HubPairing.handshakeUrl("ws://h:8081/ws/sdk-ingest?pk=leak", "n1")
        )
    }

    @Test
    fun genuineHubReceivesHelloAndFlowsOnlyAfterProof() {
        val key = "genuine-key"
        server.enqueue(MockResponse().withWebSocketUpgrade(hubListener(proofKey = key)))

        val client = newClient(key)
        client.sendFlow(sampleFlow("queued-before-connect"))
        client.connect(server.url("/ws/sdk-ingest").toString().replace("http", "ws"))

        waitUntil { received.size >= 3 }
        assertEquals(listOf("AUTH_RESPONSE", "DEVICE_HELLO", "FLOW_CAPTURED"), received.take(3))
        assertTrue(client.statusDescription().startsWith("Connected"))
        client.disconnect()
    }

    @Test
    fun rogueHubReceivesNothing() {
        server.enqueue(MockResponse().withWebSocketUpgrade(hubListener(proofKey = "other-key")))

        val client = newClient("real-key")
        client.sendFlow(sampleFlow("must-not-leak"))
        client.connect(server.url("/ws/sdk-ingest").toString().replace("http", "ws"))

        waitUntil { client.statusDescription().startsWith("Pairing failed") }
        Thread.sleep(300)
        assertTrue("rogue hub got $received", received.isEmpty())
        assertEquals(1, server.requestCount)
        client.disconnect()
    }

    @Test
    fun unpairedClientDoesNotDial() {
        val client = newClient(null)
        client.connect(server.url("/ws/sdk-ingest").toString().replace("http", "ws"))
        Thread.sleep(300)
        assertEquals(0, server.requestCount)
        assertTrue(client.statusDescription().startsWith("Not paired"))
        assertFalse(client.statusDescription().startsWith("Connected"))
    }

    private fun hubListener(proofKey: String) = object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            val path = server.takeRequest(2, TimeUnit.SECONDS)?.path.orEmpty()
            val clientNonce = path.substringAfter("cnonce=", "").substringBefore('&')
            val hubNonce = "hub-nonce-1"
            val challenge = JSONObject()
                .put("type", "AUTH_CHALLENGE")
                .put("timestamp", 1)
                .put(
                    "payload",
                    JSONObject()
                        .put("hubNonce", hubNonce)
                        .put("hubProof", HubPairing.hubProof(proofKey, clientNonce, hubNonce))
                )
            webSocket.send(challenge.toString())
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            received.add(JSONObject(text).optString("type"))
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(1000, null)
        }
    }

    private fun newClient(key: String?) = WebSocketClient(
        deviceProvider = {
            DeviceInfo(
                id = "dev-1",
                name = "Pixel",
                osVersion = "Android 15",
                appName = "Test",
                appVersion = "1",
                connectedAt = 1
            )
        },
        pairingKeyProvider = { key },
        onRulesReceived = {}
    )

    private fun sampleFlow(id: String) = TrafficFlow(
        id = id,
        device = null,
        timestamp = 1,
        method = "GET",
        url = "https://api.example.com/x",
        host = "api.example.com",
        path = "/x",
        status = 200,
        durationMs = 1,
        request = FlowPayload(headers = emptyMap(), body = "", contentType = "", sizeBytes = 0),
        response = FlowPayload(headers = emptyMap(), body = "", contentType = "", sizeBytes = 0)
    )

    private fun waitUntil(timeoutMs: Long = 5000, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (!condition()) {
            if (System.currentTimeMillis() > deadline) throw AssertionError("condition not met in time")
            Thread.sleep(20)
        }
    }
}
