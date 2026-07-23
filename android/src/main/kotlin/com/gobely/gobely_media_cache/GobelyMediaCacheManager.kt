package com.gobely.gobely_media_cache

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.NoOpCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URI
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

internal enum class GobelyCacheState {
    missing,
    queued,
    downloading,
    partial,
    complete,
    failed,
}

internal data class GobelyCacheEntry(
    val assetId: String,
    var url: String,
    var state: GobelyCacheState,
    var targetSeconds: Double,
    var loadedSeconds: Double = 0.0,
    var expectedSeconds: Double? = null,
    var downloadedBytes: Long = 0,
    var selectedPlaylistUrl: String? = null,
    var selectedHeight: Int? = null,
    var selectedBitrate: Double? = null,
    var isPinned: Boolean = false,
    var lastAccessMs: Long = System.currentTimeMillis(),
    var error: String? = null,
    val resources: MutableSet<String> = linkedSetOf(),
    val segments: MutableList<GobelyHlsResource> = mutableListOf(),
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "assetId" to assetId,
        "url" to url,
        "state" to state.name,
        "targetSeconds" to targetSeconds,
        "loadedSeconds" to loadedSeconds,
        "expectedSeconds" to expectedSeconds,
        "downloadedBytes" to downloadedBytes,
        "localPath" to null,
        "selectedHeight" to selectedHeight,
        "selectedBitrate" to selectedBitrate,
        "isPinned" to isPinned,
        "error" to error,
    )
}

@UnstableApi
internal class GobelyMediaCacheManager(context: Context) {
    private val appContext = context.applicationContext
    private val lock = Any()
    private val preferences = appContext.getSharedPreferences(
        "gobely_media_cache_android_v1",
        Context.MODE_PRIVATE,
    )
    private val cache = SimpleCache(
        File(appContext.cacheDir, "gobely_media3_hls"),
        NoOpCacheEvictor(),
        StandaloneDatabaseProvider(appContext),
    )
    private val upstreamFactory = DefaultDataSource.Factory(
        appContext,
        DefaultHttpDataSource.Factory()
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(30_000)
            .setUserAgent("Gobely/Android Media Cache"),
    )
    private val dataSourceFactory = CacheDataSource.Factory()
        .setCache(cache)
        .setUpstreamDataSourceFactory(upstreamFactory)
        .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
    private val entries = linkedMapOf<String, GobelyCacheEntry>()
    private val scheduled = ConcurrentHashMap.newKeySet<String>()
    private val downloading = ConcurrentHashMap.newKeySet<String>()
    private var softLimitBytes = 450L * 1024 * 1024
    private var hardLimitBytes = 500L * 1024 * 1024
    private var maxConcurrentDownloads = 2
    private val executor = ThreadPoolExecutor(
        2,
        2,
        20,
        TimeUnit.SECONDS,
        LinkedBlockingQueue(),
    ).apply { allowCoreThreadTimeOut(true) }
    private val proxy = GobelyHlsProxyServer(this)

    init {
        restore()
    }

    fun configure(softLimit: Long, hardLimit: Long, maxConcurrent: Int) {
        synchronized(lock) {
            softLimitBytes = softLimit.coerceAtLeast(1)
            hardLimitBytes = hardLimit.coerceAtLeast(softLimitBytes)
            maxConcurrentDownloads = maxConcurrent.coerceIn(1, 2)
            if (executor.maximumPoolSize < maxConcurrentDownloads) {
                executor.maximumPoolSize = maxConcurrentDownloads
                executor.corePoolSize = maxConcurrentDownloads
            } else {
                executor.corePoolSize = maxConcurrentDownloads
                executor.maximumPoolSize = maxConcurrentDownloads
            }
            persistLocked()
            pruneLocked()
        }
    }

    fun prefetch(
        assetId: String,
        url: String,
        targetSeconds: Double,
        preferredHeight: Int,
    ): Map<String, Any?> {
        require(assetId.isNotBlank()) { "assetId is required." }
        require(isAllowedUrl(url)) { "Only HTTPS or loopback HTTP media URLs are allowed." }
        val entry: GobelyCacheEntry
        var shouldStart = false
        synchronized(lock) {
            val existing = entries[assetId]
            entry = if (existing == null || existing.url != url) {
                existing?.let { removeResourcesLocked(it) }
                GobelyCacheEntry(
                    assetId = assetId,
                    url = url,
                    state = GobelyCacheState.queued,
                    targetSeconds = targetSeconds.coerceAtLeast(0.1),
                ).also { entries[assetId] = it }
            } else {
                existing.targetSeconds = maxOf(existing.targetSeconds, targetSeconds)
                existing.lastAccessMs = System.currentTimeMillis()
                existing
            }
            val satisfied = entry.loadedSeconds + 0.001 >= minOf(
                entry.targetSeconds,
                entry.expectedSeconds ?: Double.MAX_VALUE,
            )
            if (!satisfied && scheduled.add(assetId)) {
                entry.state = GobelyCacheState.queued
                entry.error = null
                shouldStart = true
            }
            persistLocked()
        }
        if (shouldStart) {
            executor.execute { download(assetId, preferredHeight) }
        }
        return synchronized(lock) { entries.getValue(assetId).toMap() }
    }

    fun status(assetId: String): Map<String, Any?>? = synchronized(lock) {
        entries[assetId]?.also {
            refreshBytesLocked(it)
            persistLocked()
        }?.toMap()
    }

    fun entries(): List<Map<String, Any?>> = synchronized(lock) {
        entries.values.forEach(::refreshBytesLocked)
        persistLocked()
        entries.values.sortedByDescending { it.lastAccessMs }.map { it.toMap() }
    }

    fun stats(): Map<String, Any> = synchronized(lock) {
        mapOf(
            "totalBytes" to cache.cacheSpace,
            "softLimitBytes" to softLimitBytes,
            "hardLimitBytes" to hardLimitBytes,
            "activeDownloads" to downloading.size,
            "queuedDownloads" to executor.queue.size,
            "entryCount" to entries.size,
        )
    }

    fun playbackUrl(assetId: String, fallbackUrl: String): String {
        val source = synchronized(lock) {
            entries[assetId]?.also {
                it.lastAccessMs = System.currentTimeMillis()
                it.isPinned = true
                persistLocked()
            }?.selectedPlaylistUrl ?: fallbackUrl
        }
        return proxy.url(assetId, source)
    }

    fun setPinned(assetId: String, pinned: Boolean) = synchronized(lock) {
        entries[assetId]?.let {
            it.isPinned = pinned
            it.lastAccessMs = System.currentTimeMillis()
            persistLocked()
        }
    }

    fun touch(assetId: String) = synchronized(lock) {
        entries[assetId]?.let {
            it.lastAccessMs = System.currentTimeMillis()
            persistLocked()
        }
    }

    fun remove(assetId: String) = synchronized(lock) {
        scheduled.remove(assetId)
        entries.remove(assetId)?.let(::removeResourcesLocked)
        persistLocked()
    }

    fun prune() = synchronized(lock) {
        pruneLocked()
        persistLocked()
    }

    fun networkClass(): String {
        val manager = appContext.getSystemService(Context.CONNECTIVITY_SERVICE)
            as ConnectivityManager
        val network = manager.activeNetwork ?: return "offline"
        val capabilities = manager.getNetworkCapabilities(network) ?: return "offline"
        if (!capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
            return "offline"
        }
        if (manager.restrictBackgroundStatus ==
            ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED
        ) {
            return "lowData"
        }
        return when {
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            else -> "other"
        }
    }

    fun newDataSource(): CacheDataSource = dataSourceFactory.createDataSource()

    fun recordPlaybackResource(assetId: String, url: String) = synchronized(lock) {
        entries[assetId]?.let {
            it.resources += url
            it.lastAccessMs = System.currentTimeMillis()
            refreshBytesLocked(it)
            persistLocked()
        }
    }

    private fun download(assetId: String, preferredHeight: Int) {
        if (!scheduled.contains(assetId)) return
        downloading += assetId
        val job = synchronized(lock) {
            entries[assetId]?.also {
                it.state = GobelyCacheState.downloading
                persistLocked()
            }
        }
        if (job == null) {
            downloading.remove(assetId)
            scheduled.remove(assetId)
            return
        }
        try {
            val masterContent = readText(job.url)
            val variants = GobelyHls.variants(masterContent, job.url)
            val selected = variants.takeIf { it.isNotEmpty() }
                ?.let { GobelyHls.selectVariant(it, preferredHeight) }
            val mediaUrl = selected?.url ?: job.url
            val mediaContent = if (mediaUrl == job.url) masterContent else readText(mediaUrl)
            val plan = GobelyHls.mediaPlan(
                mediaContent,
                mediaUrl,
                job.targetSeconds,
                selected,
            )
            synchronized(lock) {
                entries[assetId]?.let {
                    it.selectedPlaylistUrl = plan.playlistUrl
                    it.selectedHeight = plan.selectedHeight
                    it.selectedBitrate = plan.selectedBitrate
                    it.expectedSeconds = plan.expectedSeconds
                    it.loadedSeconds = 0.0
                    it.resources += job.url
                    it.resources += plan.playlistUrl
                    it.resources += plan.trackedUrls
                    it.segments.clear()
                    it.segments += plan.resources.filter { resource -> resource.duration != null }
                    persistLocked()
                }
            }
            cacheResource(job.url)
            if (mediaUrl != job.url) cacheResource(mediaUrl)
            for (resource in plan.resources) {
                if (!scheduled.contains(assetId)) return
                cacheResource(resource.url)
                synchronized(lock) {
                    entries[assetId]?.let {
                        if (resource.duration != null) {
                            it.loadedSeconds += resource.duration
                        }
                        refreshBytesLocked(it)
                        persistLocked()
                    }
                }
            }
            synchronized(lock) {
                entries[assetId]?.let {
                    it.state = if (it.loadedSeconds + 0.001 >= (it.expectedSeconds ?: Double.MAX_VALUE)) {
                        GobelyCacheState.complete
                    } else {
                        GobelyCacheState.partial
                    }
                    it.error = null
                    refreshBytesLocked(it)
                }
                pruneLocked()
                persistLocked()
            }
        } catch (error: Throwable) {
            synchronized(lock) {
                entries[assetId]?.let {
                    it.state = GobelyCacheState.failed
                    it.error = error.message ?: error.javaClass.simpleName
                    refreshBytesLocked(it)
                }
                persistLocked()
            }
        } finally {
            downloading.remove(assetId)
            scheduled.remove(assetId)
        }
    }

    private fun readText(url: String): String {
        val dataSource = newDataSource()
        val output = ByteArrayOutputStream()
        try {
            dataSource.open(DataSpec.Builder().setUri(url).build())
            val buffer = ByteArray(16 * 1024)
            while (true) {
                val count = dataSource.read(buffer, 0, buffer.size)
                if (count == C.RESULT_END_OF_INPUT) break
                if (count > 0) {
                    output.write(buffer, 0, count)
                    require(output.size() <= 4 * 1024 * 1024) { "HLS playlist is too large." }
                }
            }
        } finally {
            dataSource.close()
        }
        return output.toString(Charsets.UTF_8.name())
    }

    private fun cacheResource(url: String) {
        CacheWriter(
            newDataSource(),
            DataSpec.Builder().setUri(url).build(),
            null,
            null,
        ).cache()
    }

    private fun refreshBytesLocked(entry: GobelyCacheEntry) {
        entry.downloadedBytes = entry.resources.sumOf { resource ->
            cache.getCachedBytes(resource, 0, Long.MAX_VALUE)
        }
    }

    private fun removeResourcesLocked(entry: GobelyCacheEntry) {
        entry.resources.forEach { cache.removeResource(it) }
    }

    private fun pruneLocked() {
        if (cache.cacheSpace <= hardLimitBytes && cache.cacheSpace <= softLimitBytes) return
        val candidates = entries.values
            .filter { !it.isPinned && !scheduled.contains(it.assetId) }
            .sortedBy { it.lastAccessMs }
        for (entry in candidates) {
            if (cache.cacheSpace <= softLimitBytes) break
            entries.remove(entry.assetId)
            removeResourcesLocked(entry)
        }
    }

    private fun persistLocked() {
        val array = JSONArray()
        entries.values.forEach { entry ->
            array.put(JSONObject().apply {
                put("assetId", entry.assetId)
                put("url", entry.url)
                put("state", entry.state.name)
                put("targetSeconds", entry.targetSeconds)
                put("loadedSeconds", entry.loadedSeconds)
                put("expectedSeconds", entry.expectedSeconds)
                put("downloadedBytes", entry.downloadedBytes)
                put("selectedPlaylistUrl", entry.selectedPlaylistUrl)
                put("selectedHeight", entry.selectedHeight)
                put("selectedBitrate", entry.selectedBitrate)
                put("isPinned", entry.isPinned)
                put("lastAccessMs", entry.lastAccessMs)
                put("error", entry.error)
                put("resources", JSONArray(entry.resources))
                put("segments", JSONArray().apply {
                    entry.segments.forEach { segment ->
                        put(JSONObject().apply {
                            put("url", segment.url)
                            put("duration", segment.duration)
                        })
                    }
                })
            })
        }
        preferences.edit()
            .putLong("softLimitBytes", softLimitBytes)
            .putLong("hardLimitBytes", hardLimitBytes)
            .putInt("maxConcurrentDownloads", maxConcurrentDownloads)
            .putString("entries", array.toString())
            .apply()
    }

    private fun restore() = synchronized(lock) {
        softLimitBytes = preferences.getLong("softLimitBytes", softLimitBytes)
        hardLimitBytes = preferences.getLong("hardLimitBytes", hardLimitBytes)
        maxConcurrentDownloads = preferences.getInt("maxConcurrentDownloads", 2).coerceIn(1, 2)
        executor.corePoolSize = maxConcurrentDownloads
        executor.maximumPoolSize = maxConcurrentDownloads
        val array = JSONArray(preferences.getString("entries", "[]"))
        for (index in 0 until array.length()) {
            val json = array.getJSONObject(index)
            val entry = GobelyCacheEntry(
                assetId = json.getString("assetId"),
                url = json.getString("url"),
                state = runCatching {
                    GobelyCacheState.valueOf(json.optString("state", "missing"))
                }.getOrDefault(GobelyCacheState.missing),
                targetSeconds = json.optDouble("targetSeconds", 15.0),
                loadedSeconds = json.optDouble("loadedSeconds", 0.0),
                expectedSeconds = json.optNullableDouble("expectedSeconds"),
                downloadedBytes = json.optLong("downloadedBytes", 0),
                selectedPlaylistUrl = json.optNullableString("selectedPlaylistUrl"),
                selectedHeight = json.optNullableInt("selectedHeight"),
                selectedBitrate = json.optNullableDouble("selectedBitrate"),
                isPinned = json.optBoolean("isPinned", false),
                lastAccessMs = json.optLong("lastAccessMs", System.currentTimeMillis()),
                error = json.optNullableString("error"),
            )
            json.optJSONArray("resources")?.let { resources ->
                for (resourceIndex in 0 until resources.length()) {
                    entry.resources += resources.getString(resourceIndex)
                }
            }
            json.optJSONArray("segments")?.let { segments ->
                for (segmentIndex in 0 until segments.length()) {
                    val segment = segments.getJSONObject(segmentIndex)
                    entry.segments += GobelyHlsResource(
                        segment.getString("url"),
                        segment.optNullableDouble("duration"),
                    )
                }
            }
            if (entry.state == GobelyCacheState.downloading ||
                entry.state == GobelyCacheState.queued
            ) {
                entry.state = if (entry.loadedSeconds > 0) {
                    GobelyCacheState.partial
                } else {
                    GobelyCacheState.missing
                }
            }
            refreshBytesLocked(entry)
            entries[entry.assetId] = entry
        }
    }

    private fun isAllowedUrl(value: String): Boolean = runCatching {
        val uri = URI(value)
        uri.scheme.equals("https", ignoreCase = true) ||
            (uri.scheme.equals("http", ignoreCase = true) &&
                (uri.host == "127.0.0.1" || uri.host == "localhost" || uri.host == "::1"))
    }.getOrDefault(false)
}

private fun JSONObject.optNullableString(key: String): String? =
    if (isNull(key)) null else optString(key).takeIf(String::isNotBlank)

private fun JSONObject.optNullableDouble(key: String): Double? =
    if (isNull(key) || !has(key)) null else optDouble(key)

private fun JSONObject.optNullableInt(key: String): Int? =
    if (isNull(key) || !has(key)) null else optInt(key)
