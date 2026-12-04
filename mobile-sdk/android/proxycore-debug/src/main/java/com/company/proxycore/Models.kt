package com.company.proxycore

import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.nio.charset.StandardCharsets
import java.util.UUID

object ProxyCoreEventType {
    const val DEVICE_HELLO = "DEVICE_HELLO"
    const val FLOW_CAPTURED = "FLOW_CAPTURED"
    const val HANDOFF_FOCUS = "HANDOFF_FOCUS"
    const val SYNC_RULES = "SYNC_RULES"
    const val HEARTBEAT = "HEARTBEAT"
    const val ACK = "ACK"
    const val AUTH_CHALLENGE = "AUTH_CHALLENGE"
    const val AUTH_RESPONSE = "AUTH_RESPONSE"
    const val ALIAS_RULES_SYNC = "rules.sync"
}

data class DeviceInfo(
    val id: String,
    val name: String,
    val platform: String = "android",
    val osVersion: String,
    val appName: String,
    val appVersion: String,
    val connectedAt: Long
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("name", name)
        put("platform", platform)
        put("osVersion", osVersion)
        put("appName", appName)
        put("appVersion", appVersion)
        put("connectedAt", connectedAt)
    }
}

data class FlowPayload(
    val headers: Map<String, String>,
    val body: String,
    val contentType: String,
    val sizeBytes: Int
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("headers", JSONObject(headers))
        put("body", body)
        put("contentType", contentType)
        put("sizeBytes", sizeBytes)
    }
}

data class TrafficFlow(
    val id: String = UUID.randomUUID().toString(),
    val source: String = "android-sdk",
    val device: DeviceInfo?,
    val timestamp: Long,
    val method: String,
    val url: String,
    val host: String,
    val path: String,
    val status: Int,
    val durationMs: Long,
    val request: FlowPayload,
    val response: FlowPayload,
    val isMocked: Boolean = false,
    val mockRuleId: String? = null
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("source", source)
        put("device", device?.toJson() ?: JSONObject.NULL)
        put("timestamp", timestamp)
        put("method", method)
        put("url", url)
        put("host", host)
        put("path", path)
        put("status", status)
        put("durationMs", durationMs)
        put("request", request.toJson())
        put("response", response.toJson())
        put("isMocked", isMocked)
        put("mockRuleId", mockRuleId ?: JSONObject.NULL)
    }
}

data class MapLocalRule(
    val id: String,
    val name: String,
    val enabled: Boolean,
    val method: String = "ANY",
    val urlPattern: String,
    val statusCode: Int,
    val responseHeaders: Map<String, String>,
    val responseBody: String,
    val delayMs: Int = 0
) {
    private val compiledRegex: Regex? = runCatching { Regex(urlPattern) }.getOrNull()

    fun matches(requestMethod: String, rawUrl: String): Boolean {
        if (!enabled) return false
        val normalized = method.trim().uppercase()
        if (normalized.isNotEmpty() && normalized != "ANY" && normalized != "*" && normalized != requestMethod.uppercase()) {
            return false
        }
        return rawUrl.contains(urlPattern) || compiledRegex?.containsMatchIn(rawUrl) == true
    }

    companion object {
        fun fromJsonArray(array: JSONArray?): List<MapLocalRule> {
            if (array == null) return emptyList()
            val list = ArrayList<MapLocalRule>(array.length())
            for (i in 0 until array.length()) {
                val obj = array.optJSONObject(i) ?: continue
                val headersObj = obj.optJSONObject("responseHeaders")
                val headers = LinkedHashMap<String, String>()
                if (headersObj != null) {
                    val keys = headersObj.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        headers[k] = headersObj.optString(k, "")
                    }
                }
                list.add(
                    MapLocalRule(
                        id = obj.optString("id"),
                        name = obj.optString("name"),
                        enabled = obj.optBoolean("enabled", false),
                        method = obj.optString("method", "ANY"),
                        urlPattern = obj.optString("urlPattern"),
                        statusCode = obj.optInt("statusCode", 200),
                        responseHeaders = headers,
                        responseBody = obj.optString("responseBody", ""),
                        delayMs = obj.optInt("delayMs", 0)
                    )
                )
            }
            return list
        }
    }
}

data class WSEnvelope(
    val type: String,
    val timestamp: Long = System.currentTimeMillis(),
    val payload: JSONObject
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("type", type)
        put("timestamp", timestamp)
        put("payload", payload)
    }
}

object BodySanitizer {
    const val MAX_BODY_BYTES = 1 * 1024 * 1024 // 1 MB

    private val binaryContentTypePrefixes = listOf(
        "image/",
        "video/",
        "audio/",
        "font/",
        "application/octet-stream",
        "application/zip",
        "application/pdf"
    )

    fun sanitize(bytes: ByteArray, contentType: String): String {
        if (bytes.isEmpty()) return ""
        val lowerCt = contentType.lowercase()
        if (binaryContentTypePrefixes.any { lowerCt.contains(it) }) {
            return "[binary payload omitted: ${bytes.size} bytes]"
        }

        if (bytes.size <= MAX_BODY_BYTES) {
            return if (isValidUtf8(bytes, bytes.size)) {
                String(bytes, StandardCharsets.UTF_8)
            } else {
                "[binary payload omitted: ${bytes.size} bytes]"
            }
        }

        // Truncate safely on multi-byte UTF-8 boundary (walk back 0..3 bytes).
        for (trim in 0..3) {
            val endIdx = (MAX_BODY_BYTES - trim).coerceAtLeast(0)
            if (isValidUtf8(bytes, endIdx)) {
                return String(bytes, 0, endIdx, StandardCharsets.UTF_8) + "\n...[truncated at 1MB]"
            }
        }
        return "[binary payload omitted: ${bytes.size} bytes]"
    }

    private fun isValidUtf8(bytes: ByteArray, length: Int): Boolean {
        return try {
            StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(bytes, 0, length))
            true
        } catch (_: CharacterCodingException) {
            false
        }
    }
}
