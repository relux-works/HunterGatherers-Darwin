package org.tundraclans.game

import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.Locale
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

internal data class NativeInvite(val endpoint: String, val code: String) {
    val appLink: String
        get() =
            "tundraclans://join?server=" + URLEncoder.encode(endpoint, "UTF-8") + "&room=" + code

    companion object {
        fun read(raw: String): NativeInvite? = runCatching {
            val text = raw.trim()
            require(text.length in 1..2048)
            val uri = URI(text)
            require(uri.rawFragment == null && uri.rawUserInfo == null)
            val query =
                uri.rawQuery?.split('&')?.map { pair ->
                    require('=' in pair)
                    URLDecoder.decode(pair.substringBefore('='), "UTF-8") to
                        URLDecoder.decode(pair.substringAfter('='), "UTF-8")
                } ?: error("room query missing")
            require(query.map { it.first }.distinct().size == query.size)
            val params = query.toMap()
            val code = params.getValue("room").uppercase(Locale.ROOT)
            require(Regex("[A-Z2-9]{6}").matches(code))
            val server =
                when (uri.scheme?.lowercase(Locale.ROOT)) {
                    "https",
                    "http" -> {
                        require(params.keys == setOf("room"))
                        requireNotNull(text.toHttpUrlOrNull())
                            .newBuilder()
                            .query(null)
                            .build()
                            .toString()
                    }
                    "tundraclans" -> {
                        require(
                            uri.rawAuthority == "join" &&
                                uri.rawPath in listOf("", "/") &&
                                params.keys == setOf("room", "server")
                        )
                        val s = params.getValue("server")
                        val parsed = URI(s)
                        require(parsed.rawQuery == null && parsed.rawFragment == null)
                        s
                    }
                    else -> error("unsupported invitation")
                }
            NativeInvite(RoomBackend.base(server).toString(), code)
        }
            .getOrNull()
    }
}
