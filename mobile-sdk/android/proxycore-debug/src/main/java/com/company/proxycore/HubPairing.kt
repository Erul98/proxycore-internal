package com.company.proxycore

import java.net.URLDecoder
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Pairing between the SDK and one Desktop Hub (specs/02-api-contract.md, "SDK pairing handshake").
 *
 * The Hub's QR code carries its pairing key as `?pk=<key>`. The SDK stores it and never sends it:
 * both sides prove they hold it with HMAC-SHA256 over two fresh nonces, and the SDK sends no device
 * info or flows until the Hub has proven it first.
 */
internal object HubPairing {
    const val KEY_QUERY_NAME = "pk"
    const val CLIENT_NONCE_QUERY_NAME = "cnonce"
    private const val HUB_LABEL = "proxycore-hub"
    private const val SDK_LABEL = "proxycore-sdk"

    private val random = SecureRandom()

    /** Splits a pairing URL into the connect URL (without `pk`) and the key, if any. */
    fun extractKey(rawUrl: String): Pair<String, String?> {
        val queryStart = rawUrl.indexOf('?')
        if (queryStart < 0) return rawUrl to null
        val base = rawUrl.substring(0, queryStart)
        var key: String? = null
        val rest = rawUrl.substring(queryStart + 1).split('&').filter { part ->
            val name = part.substringBefore('=')
            if (name == KEY_QUERY_NAME) {
                key = URLDecoder.decode(part.substringAfter('=', ""), StandardCharsets.UTF_8.name())
                false
            } else {
                part.isNotEmpty()
            }
        }
        val stripped = if (rest.isEmpty()) base else base + "?" + rest.joinToString("&")
        return stripped to key?.takeIf { it.isNotEmpty() }
    }

    /** The URL the SDK dials: the Hub URL without `pk`, plus a fresh client nonce. */
    fun handshakeUrl(url: String, clientNonce: String): String {
        val (stripped, _) = extractKey(url)
        val separator = if (stripped.contains('?')) "&" else "?"
        return stripped + separator + CLIENT_NONCE_QUERY_NAME + "=" +
            URLEncoder.encode(clientNonce, StandardCharsets.UTF_8.name())
    }

    fun makeNonce(): String {
        val bytes = ByteArray(16)
        random.nextBytes(bytes)
        return bytes.toHex()
    }

    fun hubProof(key: String, clientNonce: String, hubNonce: String): String =
        proof(HUB_LABEL, key, clientNonce, hubNonce)

    fun sdkProof(key: String, clientNonce: String, hubNonce: String): String =
        proof(SDK_LABEL, key, clientNonce, hubNonce)

    fun proofsMatch(a: String, b: String): Boolean =
        MessageDigest.isEqual(a.toByteArray(StandardCharsets.UTF_8), b.toByteArray(StandardCharsets.UTF_8))

    private fun proof(label: String, key: String, clientNonce: String, hubNonce: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key.toByteArray(StandardCharsets.UTF_8), "HmacSHA256"))
        return mac.doFinal("$label|$clientNonce|$hubNonce".toByteArray(StandardCharsets.UTF_8)).toHex()
    }

    private fun ByteArray.toHex(): String = joinToString("") { "%02x".format(it) }
}
