package org.tundraclans.game

import java.io.IOException
import java.security.SecureRandom
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okio.ByteString.Companion.toByteString
import org.json.JSONObject

internal class RoomFailure(val status: Int) : IOException("Room request failed ($status)")

internal class RoomBackend(
    private val client: OkHttpClient =
        OkHttpClient.Builder()
            .connectTimeout(8, TimeUnit.SECONDS)
            .callTimeout(28, TimeUnit.SECONDS)
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
) {
    companion object {
        fun base(text: String): HttpUrl {
            val url = text.trim().toHttpUrlOrNull() ?: throw IllegalArgumentException("endpoint")
            val debugLoopback =
                BuildConfig.ALLOW_LOOPBACK_HTTP &&
                    url.scheme == "http" &&
                    url.host in setOf("localhost", "127.0.0.1")
            require(
                (url.scheme == "https" || debugLoopback) &&
                    url.username.isEmpty() &&
                    url.password.isEmpty()
            ) {
                "endpoint"
            }
            return url.newBuilder()
                .query(null)
                .fragment(null)
                .apply {
                    if (!url.encodedPath.endsWith('/')) addPathSegment("")
                }
                .build()
        }

        fun capability(): String =
            ByteArray(32).also(SecureRandom()::nextBytes).let {
                it.toByteString().base64Url().trimEnd('=')
            }
    }

    suspend fun request(
        endpoint: String,
        path: String,
        token: String,
        body: JSONObject? = null,
    ): JSONObject {
        val url =
            base(endpoint).resolve("api/v1/$path") ?: throw IllegalArgumentException("endpoint")
        val request =
            Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $token")
                .header("Accept", "application/json")
                .header("Cache-Control", "no-store")
        if (body != null)
            request.post(body.toString().toRequestBody("application/json".toMediaType()))
        return suspendCancellableCoroutine { continuation ->
            val call = client.newCall(request.build())
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(
                object : Callback {
                    override fun onFailure(call: Call, e: IOException) {
                        if (continuation.isActive) continuation.resumeWithException(e)
                    }

                    override fun onResponse(call: Call, response: Response) {
                        response.use {
                            try {
                                if (!it.isSuccessful) throw RoomFailure(it.code)
                                val source =
                                    it.body?.source() ?: throw IOException("empty response")
                                if (source.request(1_048_577L))
                                    throw IOException("room response exceeds limit")
                                val result = JSONObject(source.readUtf8())
                                if (continuation.isActive) continuation.resume(result)
                            } catch (e: Exception) {
                                if (continuation.isActive) continuation.resumeWithException(e)
                            }
                        }
                    }
                }
            )
        }
    }
}
