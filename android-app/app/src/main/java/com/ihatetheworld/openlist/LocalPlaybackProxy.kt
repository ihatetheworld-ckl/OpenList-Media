package com.ihatetheworld.openlist

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URL
import java.util.LinkedHashMap
import java.util.UUID
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.atomic.AtomicBoolean

class LocalPlaybackProxy(
    private val upstreamUrl: String,
    private val fileSize: Long,
    fileName: String,
    private val chunkSize: Long = 4L * 1024L * 1024L,
    private val maxCachedChunks: Int = 8, // 32 MB LRU
    private val prefetchAhead: Int = 4,
) {
    private val videoExt = fileName.substringAfterLast('.', "mp4").lowercase()
        .filter { it in 'a'..'z' || it in '0'..'9' }.ifEmpty { "mp4" }
    private val token = UUID.randomUUID().toString().replace("-", "").take(12)
    private val running = AtomicBoolean(false)
    private val serverExecutor = Executors.newCachedThreadPool()
    private val fetchExecutor = Executors.newFixedThreadPool(prefetchAhead + 2)
    private var serverSocket: ServerSocket? = null

    private val cacheLock = Any()
    private val lruChunks = object : LinkedHashMap<Long, ByteArray>(maxCachedChunks + 2, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, ByteArray>?): Boolean {
            return size > maxCachedChunks
        }
    }
    private val inflight = ConcurrentHashMap<Long, Future<ByteArray>>()

    fun start(): String {
        if (fileSize <= 0L) return upstreamUrl
        val socket = ServerSocket(0, 16, InetAddress.getLoopbackAddress())
        serverSocket = socket
        running.set(true)
        prewarm()

        serverExecutor.execute {
            while (running.get() && !socket.isClosed) {
                try {
                    val client = socket.accept()
                    client.tcpNoDelay = true
                    serverExecutor.execute { handleClient(client) }
                } catch (_: Throwable) {
                    break
                }
            }
        }
        return "http://127.0.0.1:${socket.localPort}/stream/$token/video.$videoExt"
    }

    fun stop() {
        if (!running.compareAndSet(true, false)) return
        try { serverSocket?.close() } catch (_: Throwable) {}
        serverSocket = null
        inflight.values.forEach { it.cancel(true) }
        inflight.clear()
        synchronized(cacheLock) { lruChunks.clear() }
        fetchExecutor.shutdownNow()
        serverExecutor.shutdownNow()
    }

    private fun prewarm() {
        val totalChunks = (fileSize + chunkSize - 1L) / chunkSize
        fetchExecutor.execute {
            runCatching { getChunk(0L) }
            if (totalChunks > 1L) {
                runCatching { getChunk(totalChunks - 1L) }
            }
        }
    }

    private fun schedulePrefetch(afterIndex: Long) {
        val totalChunks = (fileSize + chunkSize - 1L) / chunkSize
        for (d in 1..prefetchAhead) {
            val next = afterIndex + d
            if (next >= totalChunks) break
            val alreadyCached = synchronized(cacheLock) { lruChunks.containsKey(next) }
            if (alreadyCached || inflight.containsKey(next)) continue
            fetchExecutor.execute {
                if (running.get()) {
                    runCatching { getChunk(next) }
                }
            }
        }
    }

    private fun getChunk(index: Long): ByteArray {
        synchronized(cacheLock) {
            lruChunks[index]?.let { return it }
        }
        if (!running.get()) throw IOException("Proxy stopped")

        val future = inflight.computeIfAbsent(index) {
            fetchExecutor.submit(Callable {
                val start = index * chunkSize
                val end = minOf(fileSize - 1L, start + chunkSize - 1L)
                fetchWithRetry(start, end)
            })
        }
        return try {
            val data = future.get()
            synchronized(cacheLock) {
                if (running.get()) {
                    lruChunks[index] = data
                }
            }
            data
        } finally {
            inflight.remove(index, future)
        }
    }

    private fun fetchWithRetry(start: Long, end: Long): ByteArray {
        val backoffs = longArrayOf(0L, 200L, 500L)
        var lastError: Throwable? = null
        for (delayMs in backoffs) {
            if (!running.get()) throw IOException("Proxy stopped")
            if (delayMs > 0L) Thread.sleep(delayMs)
            var conn: HttpURLConnection? = null
            try {
                conn = (URL(upstreamUrl).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 15_000
                    readTimeout = 20_000
                    instanceFollowRedirects = true
                    setRequestProperty("Range", "bytes=$start-$end")
                }
                val code = conn.responseCode
                if (code >= 400) throw IOException("Upstream HTTP $code")
                val bytes = conn.inputStream.use { it.readBytes() }
                if (bytes.isNotEmpty()) return bytes
                throw IOException("Empty chunk")
            } catch (t: Throwable) {
                lastError = t
            } finally {
                conn?.disconnect()
            }
        }
        throw lastError ?: IOException("Range fetch failed")
    }

    private fun handleClient(socket: Socket) {
        socket.use { sock ->
            try {
                val input = BufferedInputStream(sock.getInputStream())
                val headerBuf = ByteArrayOutputStream()
                var b1 = -1; var b2 = -1; var b3 = -1; var b4: Int
                while (headerBuf.size() < 65_536) {
                    val ch = input.read()
                    if (ch == -1) return
                    headerBuf.write(ch)
                    b4 = b3; b3 = b2; b2 = b1; b1 = ch
                    if (b4 == '\r'.code && b3 == '\n'.code && b2 == '\r'.code && b1 == '\n'.code) break
                }
                val reqLines = headerBuf.toString(Charsets.UTF_8.name()).split("\r\n")
                val first = reqLines.firstOrNull()?.split(" ") ?: return
                if (first.size < 2) return
                val method = first[0].uppercase()
                val path = first[1].substringBefore('?')
                val headers = HashMap<String, String>()
                for (line in reqLines.drop(1)) {
                    val idx = line.indexOf(':')
                    if (idx > 0) headers[line.substring(0, idx).trim().lowercase()] = line.substring(idx + 1).trim()
                }

                val out = sock.getOutputStream()
                if (method == "OPTIONS") {
                    out.write("HTTP/1.1 200 OK\r\nAllow: GET, HEAD, OPTIONS\r\nAccept-Ranges: bytes\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray(Charsets.US_ASCII))
                    out.flush()
                    return
                }
                if (method != "GET" && method != "HEAD") {
                    out.write("HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray(Charsets.US_ASCII))
                    out.flush()
                    return
                }
                if (!path.startsWith("/stream/$token/video.")) {
                    out.write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray(Charsets.US_ASCII))
                    out.flush()
                    return
                }

                val range = parseRange(headers["range"], fileSize)
                if (range == null) {
                    out.write("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */$fileSize\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray(Charsets.US_ASCII))
                    out.flush()
                    return
                }
                val (code, reason, start, end) = range
                val len = end - start + 1L
                val respHdr = buildString {
                    append("HTTP/1.1 ").append(code).append(' ').append(reason).append("\r\n")
                    append("Content-Type: ").append(mimeType()).append("\r\n")
                    append("Accept-Ranges: bytes\r\n")
                    append("Content-Length: ").append(len).append("\r\n")
                    if (code == 206) append("Content-Range: bytes $start-$end/$fileSize\r\n")
                    append("Connection: close\r\n\r\n")
                }
                out.write(respHdr.toByteArray(Charsets.US_ASCII))
                out.flush()
                if (method == "HEAD") return

                var cursor = start
                while (cursor <= end && running.get()) {
                    val idx = cursor / chunkSize
                    val inChunk = (cursor % chunkSize).toInt()
                    val chunk = getChunk(idx)
                    schedulePrefetch(idx)
                    if (inChunk >= chunk.size) break
                    val want = minOf(262_144L, end - cursor + 1L, (chunk.size - inChunk).toLong()).toInt()
                    out.write(chunk, inChunk, want)
                    cursor += want.toLong()
                }
                out.flush()
            } catch (_: Throwable) {
            }
        }
    }

    private data class RangeSpec(val code: Int, val reason: String, val start: Long, val end: Long)

    private fun parseRange(raw: String?, total: Long): RangeSpec? {
        if (raw.isNullOrBlank()) return RangeSpec(200, "OK", 0L, maxOf(0L, total - 1L))
        val clean = raw.trim().lowercase()
        if (!clean.startsWith("bytes=")) return RangeSpec(200, "OK", 0L, maxOf(0L, total - 1L))
        val spec = clean.removePrefix("bytes=").substringBefore(',')
        val parts = spec.split('-', limit = 2)
        if (parts.size != 2) return null
        if (parts[0].isEmpty()) {
            val suffix = parts[1].toLongOrNull() ?: return null
            if (suffix <= 0L) return null
            return RangeSpec(206, "Partial Content", maxOf(0L, total - suffix), maxOf(0L, total - 1L))
        }
        val start = parts[0].toLongOrNull() ?: return null
        if (start < 0L || start >= total) return null
        val end = if (parts[1].isEmpty()) total - 1L else minOf(total - 1L, parts[1].toLongOrNull() ?: return null)
        if (end < start) return null
        return RangeSpec(206, "Partial Content", start, end)
    }

    private fun mimeType(): String = when (videoExt) {
        "mkv" -> "video/x-matroska"
        "mov" -> "video/quicktime"
        "ts", "m2ts" -> "video/mp2t"
        "webm" -> "video/webm"
        "avi" -> "video/x-msvideo"
        else -> "video/mp4"
    }
}
