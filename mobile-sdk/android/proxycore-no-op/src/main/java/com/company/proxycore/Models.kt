package com.company.proxycore

import java.util.UUID

data class DeviceInfo(
    val id: String = "",
    val name: String = "",
    val platform: String = "android",
    val osVersion: String = "",
    val appName: String = "",
    val appVersion: String = "",
    val connectedAt: Long = 0L
)

data class FlowPayload(
    val headers: Map<String, String> = emptyMap(),
    val body: String = "",
    val contentType: String = "",
    val sizeBytes: Int = 0
)

data class TrafficFlow(
    val id: String = UUID.randomUUID().toString(),
    val source: String = "android-sdk",
    val device: DeviceInfo? = null,
    val timestamp: Long = 0L,
    val method: String = "",
    val url: String = "",
    val host: String = "",
    val path: String = "",
    val status: Int = 0,
    val durationMs: Long = 0L,
    val request: FlowPayload = FlowPayload(),
    val response: FlowPayload = FlowPayload(),
    val isMocked: Boolean = false,
    val mockRuleId: String? = null
)

data class MapLocalRule(
    val id: String = "",
    val name: String = "",
    val enabled: Boolean = false,
    val method: String = "ANY",
    val urlPattern: String = "",
    val statusCode: Int = 200,
    val responseHeaders: Map<String, String> = emptyMap(),
    val responseBody: String = "",
    val delayMs: Int = 0
)
