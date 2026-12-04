package com.company.proxycore

import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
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
import java.nio.charset.StandardCharsets

class ProxyCoreInterceptorTest {

    private lateinit var server: MockWebServer

    @Before
    fun setUp() {
        ProxyCore.clearCapturedFlows()
        ProxyCore.replaceRules(emptyList())
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        ProxyCore.replaceRules(emptyList())
        ProxyCore.clearCapturedFlows()
        server.shutdown()
    }

    @Test
    fun realRequestDoesNotConsumeAppResponseBodyAndCapturesFlow() {
        val expectedBody = """{"orders":[{"id":"ORD-8821","total":1850000}],"ok":true}"""
        server.enqueue(
            MockResponse()
                .setResponseCode(200)
                .setHeader("Content-Type", "application/json")
                .setHeader("X-Trace-Id", "trc-android-1")
                .setBody(expectedBody)
        )

        val client = OkHttpClient.Builder()
            .addInterceptor(ProxyCore.interceptor())
            .build()

        val reqBody = """{"cartId":"CRT-99"}""".toRequestBody("application/json".toMediaType())
        val request = Request.Builder()
            .url(server.url("/v1/orders?page=1"))
            .header("X-Client", "Android-UnitTest")
            .post(reqBody)
            .build()

        client.newCall(request).execute().use { response ->
            assertEquals(200, response.code)
            // Crucial assertion: host app must still read the complete unconsumed body.
            assertEquals(expectedBody, response.body?.string())
        }

        assertEquals(1, server.requestCount)
        val flows = ProxyCore.getCapturedFlows()
        assertEquals(1, flows.size)

        val captured = flows.first()
        assertEquals("android-sdk", captured.source)
        assertEquals("POST", captured.method)
        assertEquals("/v1/orders?page=1", captured.path)
        assertEquals(200, captured.status)
        assertEquals("""{"cartId":"CRT-99"}""", captured.request.body)
        assertEquals(expectedBody, captured.response.body)
        assertEquals("trc-android-1", captured.response.headers["X-Trace-Id"])
        assertFalse(captured.isMocked)
        assertNull(captured.mockRuleId)
    }

    @Test
    fun mapLocalRuleReturnsMockResponseWithoutCallingNetwork() {
        val mockJson = """{"success":true,"mocked":true}"""
        ProxyCore.replaceRules(
            listOf(
                MapLocalRule(
                    id = "rule-checkout-200",
                    name = "Bypass Checkout 500",
                    enabled = true,
                    method = "POST",
                    urlPattern = "/v1/cart/checkout",
                    statusCode = 201,
                    responseHeaders = mapOf("Content-Type" to "application/json"),
                    responseBody = mockJson
                )
            )
        )

        val client = OkHttpClient.Builder()
            .addInterceptor(ProxyCore.interceptor())
            .build()

        val request = Request.Builder()
            .url(server.url("/v1/cart/checkout"))
            .post("""{"item":"kb"}""".toRequestBody("application/json".toMediaType()))
            .build()

        client.newCall(request).execute().use { response ->
            assertEquals(201, response.code)
            assertEquals("true", response.header("X-ProxyCore-Mocked"))
            assertEquals("rule-checkout-200", response.header("X-ProxyCore-Rule-Id"))
            assertEquals(mockJson, response.body?.string())
        }

        // Mocked rule must short-circuit without touching MockWebServer.
        assertEquals(0, server.requestCount)

        val captured = ProxyCore.getCapturedFlows()
        assertEquals(1, flowsCount(captured))
        val flow = captured.first()
        assertTrue(flow.isMocked)
        assertEquals("rule-checkout-200", flow.mockRuleId)
        assertEquals(201, flow.status)
        assertEquals(mockJson, flow.response.body)
    }

    @Test
    fun modelsSerializationAndBodySanitizerMatchContract() {
        val device = DeviceInfo(
            id = "android-uuid-1",
            name = "Pixel 9 Pro",
            platform = "android",
            osVersion = "Android 15",
            appName = "Co.op Online Staging",
            appVersion = "3.4.1-debug",
            connectedAt = 1733123456789L
        )
        val flow = TrafficFlow(
            id = "flow-json-1",
            source = "android-sdk",
            device = device,
            timestamp = 1733123456789L,
            method = "GET",
            url = "https://api-staging.company.com/v1/orders",
            host = "api-staging.company.com",
            path = "/v1/orders",
            status = 200,
            durationMs = 45L,
            request = FlowPayload(emptyMap(), "", "", 0),
            response = FlowPayload(mapOf("Content-Type" to "application/json"), """{"ok":true}""", "application/json", 11),
            isMocked = false,
            mockRuleId = null
        )

        val envelopeJson = WSEnvelope(type = ProxyCoreEventType.FLOW_CAPTURED, payload = flow.toJson()).toJson()
        assertEquals("FLOW_CAPTURED", envelopeJson.getString("type"))
        val payloadJson = envelopeJson.getJSONObject("payload")
        assertEquals("android-sdk", payloadJson.getString("source"))
        assertEquals(200, payloadJson.getInt("status"))
        assertEquals(JSONObject.NULL, payloadJson.get("mockRuleId"))
        assertEquals("Pixel 9 Pro", payloadJson.getJSONObject("device").getString("name"))

        // BodySanitizer > 1MB truncation
        val bigText = "X".repeat(BodySanitizer.MAX_BODY_BYTES + 512).toByteArray(StandardCharsets.UTF_8)
        val sanitizedBig = BodySanitizer.sanitize(bigText, "application/json")
        assertTrue(sanitizedBig.endsWith("\n...[truncated at 1MB]"))

        // BodySanitizer binary omission
        val binary = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47)
        assertEquals("[binary payload omitted: 4 bytes]", BodySanitizer.sanitize(binary, "image/png"))
    }

    @Test
    fun networkInterceptorCapturesWireHeadersAddedAfterAppInterceptor() {
        server.enqueue(
            MockResponse()
                .setResponseCode(200)
                .addHeader("Set-Cookie", "sid=abc; Path=/; Expires=Wed, 04 Dec 2026 10:00:00 GMT; HttpOnly")
                .addHeader("Set-Cookie", "theme=dark; Max-Age=3600")
                .setBody("{}")
        )

        val cookieJar = object : CookieJar {
            override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) = Unit
            override fun loadForRequest(url: HttpUrl): List<Cookie> =
                listOf(Cookie.Builder().domain(url.host).name("session").value("s-123").build())
        }
        // Registered after ProxyCore, like many apps do: invisible to the application interceptor alone.
        val authInterceptor = Interceptor { chain ->
            chain.proceed(chain.request().newBuilder().header("Authorization", "Bearer late-token").build())
        }

        val client = OkHttpClient.Builder()
            .cookieJar(cookieJar)
            .addInterceptor(ProxyCore.interceptor())
            .addInterceptor(authInterceptor)
            .addNetworkInterceptor(ProxyCore.networkInterceptor())
            .build()

        client.newCall(Request.Builder().url(server.url("/v1/me")).build()).execute().use { it.body?.string() }

        val flow = ProxyCore.getCapturedFlows().single()
        assertEquals("Bearer late-token", flow.request.headers["Authorization"])
        assertEquals("session=s-123", flow.request.headers["Cookie"])
        assertEquals(
            "sid=abc; Path=/; Expires=Wed, 04 Dec 2026 10:00:00 GMT; HttpOnly\ntheme=dark; Max-Age=3600",
            flow.response.headers.entries.first { it.key.equals("Set-Cookie", ignoreCase = true) }.value
        )
    }

    @Test
    fun withoutNetworkInterceptorLateHeadersAreMissing() {
        server.enqueue(MockResponse().setResponseCode(200).setBody("{}"))
        val client = OkHttpClient.Builder()
            .addInterceptor(ProxyCore.interceptor())
            .addInterceptor { chain ->
                chain.proceed(chain.request().newBuilder().header("Authorization", "Bearer late").build())
            }
            .build()

        client.newCall(Request.Builder().url(server.url("/v1/me")).build()).execute().use { it.body?.string() }

        assertNull(ProxyCore.getCapturedFlows().single().request.headers["Authorization"])
    }

    private fun flowsCount(flows: List<TrafficFlow>): Int = flows.size
}
