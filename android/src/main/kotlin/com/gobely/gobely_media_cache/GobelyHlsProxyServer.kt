package com.gobely.gobely_media_cache

import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.util.Base64
import java.util.concurrent.Executors

@UnstableApi
internal class GobelyHlsProxyServer(
    private val manager: GobelyMediaCacheManager,
) {
    private val lock = Any()
    private val workers = Executors.newFixedThreadPool(4)
    private var server: ServerSocket? = null

    fun url(assetId: String, remoteUrl: String): String {
        val port = ensureStarted()
        val asset = encode(assetId)
        val remote = encode(remoteUrl)
        val suffix = when {
            isPlaylist(remoteUrl) -> ".m3u8"
            remoteUrl.contains(".m4s", ignoreCase = true) -> ".m4s"
            remoteUrl.contains(".mp4", ignoreCase = true) -> ".mp4"
            remoteUrl.contains(".aac", ignoreCase = true) -> ".aac"
            remoteUrl.contains(".ts", ignoreCase = true) -> ".ts"
            else -> ".bin"
        }
        return "http://127.0.0.1:$port/gobely-hls/media$suffix?a=$asset&u=$remote"
    }

    private fun ensureStarted(): Int = synchronized(lock) {
        server?.takeIf { !it.isClosed }?.localPort ?: ServerSocket(
            0,
            16,
            InetAddress.getByName("127.0.0.1"),
        ).also { socket ->
            server = socket
            Thread({
                while (!socket.isClosed) {
                    try {
                        val client = socket.accept()
                        workers.execute { handle(client) }
                    } catch (_: Throwable) {
                        if (!socket.isClosed) Thread.sleep(25)
                    }
                }
            }, "GobelyHlsProxyAccept").apply {
                isDaemon = true
                start()
            }
        }.localPort
    }

    private fun handle(socket: Socket) {
        socket.use { client ->
            client.soTimeout = 30_000
            val input = BufferedInputStream(client.getInputStream())
            val output = BufferedOutputStream(client.getOutputStream())
            try {
                val requestLine = readLine(input)
                if (requestLine == null) return
                val parts = requestLine.split(" ")
                if (parts.size < 2 || (parts[0] != "GET" && parts[0] != "HEAD")) {
                    writeError(output, 405, "Method Not Allowed")
                    return
                }
                val headers = mutableMapOf<String, String>()
                while (true) {
                    val line = readLine(input) ?: break
                    if (line.isEmpty()) break
                    val separator = line.indexOf(':')
                    if (separator > 0) {
                        headers[line.substring(0, separator).lowercase()] =
                            line.substring(separator + 1).trim()
                    }
                }
                val query = parts[1].substringAfter('?', "")
                val parameters = query.split('&').mapNotNull { pair ->
                    val index = pair.indexOf('=')
                    if (index <= 0) null
                    else URLDecoder.decode(pair.substring(0, index), "UTF-8") to
                        URLDecoder.decode(pair.substring(index + 1), "UTF-8")
                }.toMap()
                val assetId = parameters["a"]?.let(::decode)
                val remoteUrl = parameters["u"]?.let(::decode)
                if (assetId.isNullOrBlank() || remoteUrl.isNullOrBlank()) {
                    writeError(output, 400, "Bad Request")
                    return
                }
                manager.recordPlaybackResource(assetId, remoteUrl)
                if (isPlaylist(remoteUrl)) {
                    servePlaylist(parts[0], assetId, remoteUrl, output)
                } else {
                    serveResource(parts[0], remoteUrl, headers["range"], output)
                }
            } catch (error: Throwable) {
                runCatching { writeError(output, 502, error.message ?: "Upstream Error") }
            } finally {
                runCatching { output.flush() }
            }
        }
    }

    private fun servePlaylist(
        method: String,
        assetId: String,
        remoteUrl: String,
        output: BufferedOutputStream,
    ) {
        val dataSource = manager.newDataSource()
        val bytes = try {
            dataSource.open(DataSpec.Builder().setUri(remoteUrl).build())
            val body = mutableListOf<Byte>()
            val buffer = ByteArray(16 * 1024)
            while (true) {
                val count = dataSource.read(buffer, 0, buffer.size)
                if (count == C.RESULT_END_OF_INPUT) break
                for (index in 0 until count) body += buffer[index]
                require(body.size <= 4 * 1024 * 1024) { "HLS playlist is too large." }
            }
            body.toByteArray()
        } finally {
            dataSource.close()
        }
        val rewritten = GobelyHls.rewritePlaylist(
            bytes.toString(Charsets.UTF_8),
            remoteUrl,
        ) { childUrl -> url(assetId, childUrl) }.toByteArray(Charsets.UTF_8)
        writeHeaders(
            output,
            status = "200 OK",
            contentType = "application/vnd.apple.mpegurl",
            contentLength = rewritten.size.toLong(),
            extra = emptyList(),
        )
        if (method != "HEAD") output.write(rewritten)
    }

    private fun serveResource(
        method: String,
        remoteUrl: String,
        rangeHeader: String?,
        output: BufferedOutputStream,
    ) {
        val range = parseRange(rangeHeader)
        val builder = DataSpec.Builder().setUri(remoteUrl).setPosition(range?.first ?: 0)
        if (range?.second != null) {
            builder.setLength(range.second!! - range.first + 1)
        }
        val dataSource = manager.newDataSource()
        try {
            val openedLength = dataSource.open(builder.build())
            val partial = range != null
            val extra = if (partial && openedLength != C.LENGTH_UNSET.toLong()) {
                listOf(
                    "Content-Range: bytes ${range.first}-${range.first + openedLength - 1}/*",
                )
            } else {
                emptyList()
            }
            writeHeaders(
                output,
                status = if (partial) "206 Partial Content" else "200 OK",
                contentType = contentType(remoteUrl),
                contentLength = openedLength.takeIf { it != C.LENGTH_UNSET.toLong() },
                extra = extra,
            )
            if (method == "HEAD") return
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = dataSource.read(buffer, 0, buffer.size)
                if (count == C.RESULT_END_OF_INPUT) break
                if (count > 0) output.write(buffer, 0, count)
            }
        } finally {
            dataSource.close()
        }
    }

    private fun writeHeaders(
        output: BufferedOutputStream,
        status: String,
        contentType: String,
        contentLength: Long?,
        extra: List<String>,
    ) {
        val lines = mutableListOf(
            "HTTP/1.1 $status",
            "Content-Type: $contentType",
            "Accept-Ranges: bytes",
            "Access-Control-Allow-Origin: *",
            "Connection: close",
        )
        if (contentLength != null) lines += "Content-Length: $contentLength"
        lines += extra
        output.write((lines.joinToString("\r\n") + "\r\n\r\n").toByteArray())
    }

    private fun writeError(output: BufferedOutputStream, code: Int, message: String) {
        val body = message.toByteArray(Charsets.UTF_8)
        writeHeaders(
            output,
            "$code $message",
            "text/plain; charset=utf-8",
            body.size.toLong(),
            emptyList(),
        )
        output.write(body)
    }

    private fun readLine(input: BufferedInputStream): String? {
        val bytes = mutableListOf<Byte>()
        while (true) {
            val value = input.read()
            if (value == -1) return bytes.takeIf { it.isNotEmpty() }?.toByteArray()
                ?.toString(Charsets.UTF_8)
            if (value == '\n'.code) return bytes.toByteArray().toString(Charsets.UTF_8)
                .trimEnd('\r')
            bytes += value.toByte()
            require(bytes.size < 16 * 1024) { "HTTP header line is too large." }
        }
    }

    private fun parseRange(value: String?): Pair<Long, Long?>? {
        if (value == null || !value.startsWith("bytes=")) return null
        val range = value.removePrefix("bytes=").substringBefore(',').split('-', limit = 2)
        val start = range.firstOrNull()?.toLongOrNull() ?: return null
        val end = range.getOrNull(1)?.takeIf(String::isNotBlank)?.toLongOrNull()
        return start to end
    }

    private fun isPlaylist(url: String): Boolean =
        runCatching { java.net.URI(url).path.lowercase().endsWith(".m3u8") }.getOrDefault(false)

    private fun contentType(url: String): String = when {
        url.contains(".ts", ignoreCase = true) -> "video/mp2t"
        url.contains(".m4s", ignoreCase = true) -> "video/iso.segment"
        url.contains(".mp4", ignoreCase = true) -> "video/mp4"
        url.contains(".aac", ignoreCase = true) -> "audio/aac"
        else -> "application/octet-stream"
    }

    private fun encode(value: String): String = Base64.getUrlEncoder().withoutPadding()
        .encodeToString(value.toByteArray(StandardCharsets.UTF_8))

    private fun decode(value: String): String = String(
        Base64.getUrlDecoder().decode(value),
        StandardCharsets.UTF_8,
    )
}
