package com.company.proxycore

import okhttp3.Headers
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import java.io.IOException
import java.nio.charset.StandardCharsets

/**
 * OkHttp Interceptor that evaluates Map Local rules in RAM before proceeding
 * and captures responses safely using response.peekBody(1024 * 1024) without consuming the stream.
 *
 * As an application interceptor it only sees headers added *before* it: `Cookie` (added later by
 * OkHttp's BridgeInterceptor from the CookieJar) and headers from interceptors registered after it
 * (e.g. an auth interceptor) are missing. Pair it with [ProxyCoreNetworkInterceptor] to capture the
 * request headers exactly as sent on the wire.
 */
class ProxyCoreInterceptor : Interceptor {

    companion object {
        private const val MAX_BODY_BYTES = 1L * 1024L * 1024L // 1 MB cap
    }

    @Throws(IOException::class)
    override fun intercept(chain: Interceptor.Chain): Response {
        val wireCapture = WireHeaderCapture()
        val request = chain.request().newBuilder()
            .tag(WireHeaderCapture::class.java, wireCapture)
            .build()
        val startedAt = System.currentTimeMillis()
        val url = request.url.toString()
        val method = request.method

        val reqHeaders = HeaderFlattener.flatten(request.headers)
        val reqContentType = request.body?.contentType()?.toString()
            ?: headerIgnoreCase(reqHeaders, "Content-Type")
        val (reqBody, reqSize) = readRequestBody(request, reqContentType)

        val requestPayload = FlowPayload(
            headers = reqHeaders,
            body = reqBody,
            contentType = reqContentType,
            sizeBytes = reqSize
        )

        // 1. Evaluate Map Local rules in RAM before hitting network.
        val matchedRule = ProxyCore.matchRule(method, url)
        if (matchedRule != null) {
            if (matchedRule.delayMs > 0) {
                try {
                    Thread.sleep(matchedRule.delayMs.toLong())
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                }
            }
            val mockResponse = buildMockResponse(request, matchedRule)
            val mockBytes = matchedRule.responseBody.toByteArray(StandardCharsets.UTF_8)
            val durationMs = (System.currentTimeMillis() - startedAt).coerceAtLeast(0L)
            val resContentType = headerIgnoreCase(matchedRule.responseHeaders, "Content-Type")
                .ifEmpty { "application/json" }

            ProxyCore.recordFlow(
                TrafficFlow(
                    source = "android-sdk",
                    device = ProxyCore.currentDeviceInfo(),
                    timestamp = startedAt,
                    method = method,
                    url = url,
                    host = request.url.host,
                    path = buildPathWithQuery(request),
                    status = matchedRule.statusCode,
                    durationMs = durationMs,
                    request = requestPayload,
                    response = FlowPayload(
                        headers = matchedRule.responseHeaders,
                        body = BodySanitizer.sanitize(mockBytes, resContentType),
                        contentType = resContentType,
                        sizeBytes = mockBytes.size
                    ),
                    isMocked = true,
                    mockRuleId = matchedRule.id
                )
            )
            return mockResponse
        }

        // 2. Execute live network call.
        val response: Response
        try {
            response = chain.proceed(request)
        } catch (ioe: IOException) {
            val durationMs = (System.currentTimeMillis() - startedAt).coerceAtLeast(0L)
            val errMsg = ioe.message ?: ioe.javaClass.simpleName
            ProxyCore.recordFlow(
                TrafficFlow(
                    source = "android-sdk",
                    device = ProxyCore.currentDeviceInfo(),
                    timestamp = startedAt,
                    method = method,
                    url = url,
                    host = request.url.host,
                    path = buildPathWithQuery(request),
                    status = 0,
                    durationMs = durationMs,
                    request = wireCapture.requestHeaders?.let { requestPayload.copy(headers = it) } ?: requestPayload,
                    response = FlowPayload(
                        headers = emptyMap(),
                        body = errMsg,
                        contentType = "text/plain",
                        sizeBytes = errMsg.toByteArray(StandardCharsets.UTF_8).size
                    ),
                    isMocked = false,
                    mockRuleId = null
                )
            )
            throw ioe
        }

        // 3. Safely peek response body so downstream callers still receive full unread body.
        val peekedBytes = runCatching {
            response.peekBody(MAX_BODY_BYTES).bytes()
        }.getOrDefault(ByteArray(0))

        val resHeaders = HeaderFlattener.flatten(response.headers)
        val durationMs = (System.currentTimeMillis() - startedAt).coerceAtLeast(0L)
        val resContentType = response.header("Content-Type") ?: ""
        val liveRequestPayload = wireCapture.requestHeaders
            ?.let { requestPayload.copy(headers = it) }
            ?: requestPayload

        ProxyCore.recordFlow(
            TrafficFlow(
                source = "android-sdk",
                device = ProxyCore.currentDeviceInfo(),
                timestamp = startedAt,
                method = method,
                url = url,
                host = request.url.host,
                path = buildPathWithQuery(request),
                status = response.code,
                durationMs = durationMs,
                request = liveRequestPayload,
                response = FlowPayload(
                    headers = resHeaders,
                    body = BodySanitizer.sanitize(peekedBytes, resContentType),
                    contentType = resContentType,
                    sizeBytes = peekedBytes.size
                ),
                isMocked = false,
                mockRuleId = null
            )
        )

        return response
    }

    private fun buildMockResponse(request: Request, rule: MapLocalRule): Response {
        val contentType = headerIgnoreCase(rule.responseHeaders, "Content-Type")
            .ifEmpty { "application/json; charset=utf-8" }
        val body = rule.responseBody.toResponseBody(contentType.toMediaTypeOrNull())
        val builder = Response.Builder()
            .request(request)
            .protocol(Protocol.HTTP_1_1)
            .code(rule.statusCode)
            .message("Mocked by ProxyCore")
            .body(body)

        for ((k, v) in rule.responseHeaders) {
            builder.header(k, v)
        }
        builder.header("X-ProxyCore-Mocked", "true")
        builder.header("X-ProxyCore-Rule-Id", rule.id)
        return builder.build()
    }

    private fun buildPathWithQuery(request: Request): String {
        val path = request.url.encodedPath.ifEmpty { "/" }
        val query = request.url.encodedQuery
        return if (query.isNullOrEmpty()) path else "$path?$query"
    }

    private fun headerIgnoreCase(headers: Map<String, String>, key: String): String {
        for ((k, v) in headers) {
            if (k.equals(key, ignoreCase = true)) return v
        }
        return ""
    }

    private fun readRequestBody(request: Request, contentType: String): Pair<String, Int> {
        val body = request.body ?: return "" to 0
        return try {
            val buffer = Buffer()
            body.writeTo(buffer)
            val bytes = buffer.readByteArray()
            BodySanitizer.sanitize(bytes, contentType) to bytes.size
        } catch (_: Exception) {
            "" to 0
        }
    }
}

/**
 * Network interceptor that records the request headers as they go on the wire (after OkHttp adds
 * `Cookie`, and after every application interceptor such as auth), so QC/dev see real tokens.
 *
 * Use together with [ProxyCoreInterceptor]:
 * ```
 * OkHttpClient.Builder()
 *     .addInterceptor(ProxyCore.interceptor())
 *     .addNetworkInterceptor(ProxyCore.networkInterceptor())
 * ```
 * On its own it records nothing; the application interceptor owns the flow (Map Local, body capture).
 */
class ProxyCoreNetworkInterceptor : Interceptor {
    @Throws(IOException::class)
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        // Redirects/retries run this again: the last (final) hop wins.
        request.tag(WireHeaderCapture::class.java)?.requestHeaders = HeaderFlattener.flatten(request.headers)
        return chain.proceed(request)
    }
}

/** Per-call slot carried as a Request tag from the application to the network interceptor. */
internal class WireHeaderCapture {
    @Volatile
    var requestHeaders: Map<String, String>? = null
}

internal object HeaderFlattener {
    /**
     * Joins repeated headers case-insensitively. `Set-Cookie` values contain commas (`Expires=Wed, 04 Dec…`),
     * so they are joined with `\n` per specs/02-api-contract.md; `Cookie` with `; `; others with `, `.
     */
    fun flatten(headers: Headers): Map<String, String> {
        val map = LinkedHashMap<String, String>(headers.size)
        val canonicalName = HashMap<String, String>(headers.size)
        for (i in 0 until headers.size) {
            val lower = headers.name(i).lowercase()
            val name = canonicalName.getOrPut(lower) { headers.name(i) }
            val value = headers.value(i)
            val existing = map[name]
            map[name] = if (existing == null) value else existing + separatorFor(lower) + value
        }
        return map
    }

    private fun separatorFor(lowerName: String): String = when (lowerName) {
        "set-cookie" -> "\n"
        "cookie" -> "; "
        else -> ", "
    }
}
