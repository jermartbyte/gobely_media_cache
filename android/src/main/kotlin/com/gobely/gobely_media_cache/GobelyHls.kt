package com.gobely.gobely_media_cache

import java.net.URI

internal data class GobelyHlsVariant(
    val url: String,
    val height: Int?,
    val bitrate: Double?,
)

internal data class GobelyHlsResource(
    val url: String,
    val duration: Double?,
)

internal data class GobelyHlsPlan(
    val playlistUrl: String,
    val resources: List<GobelyHlsResource>,
    val trackedUrls: List<String>,
    val selectedHeight: Int?,
    val selectedBitrate: Double?,
    val expectedSeconds: Double,
)

internal object GobelyHls {
    fun variants(content: String, baseUrl: String): List<GobelyHlsVariant> {
        val lines = lines(content)
        return lines.mapIndexedNotNull { index, line ->
            if (!line.startsWith("#EXT-X-STREAM-INF:")) return@mapIndexedNotNull null
            val uri = lines.drop(index + 1).firstOrNull { !it.startsWith("#") }
                ?: return@mapIndexedNotNull null
            val attributes = attributes(line.removePrefix("#EXT-X-STREAM-INF:"))
            val height = attributes["RESOLUTION"]
                ?.split("x")
                ?.mapNotNull(String::toIntOrNull)
                ?.takeIf { it.size == 2 }
                ?.minOrNull()
            val bitrate = attributes["AVERAGE-BANDWIDTH"]?.toDoubleOrNull()
                ?: attributes["BANDWIDTH"]?.toDoubleOrNull()
            GobelyHlsVariant(resolve(baseUrl, uri), height, bitrate)
        }
    }

    fun selectVariant(
        variants: List<GobelyHlsVariant>,
        preferredHeight: Int,
    ): GobelyHlsVariant {
        require(variants.isNotEmpty())
        val sized = variants.filter { it.height != null }
        val atOrBelow = sized.filter { (it.height ?: 0) <= preferredHeight }
        return atOrBelow.maxWithOrNull(
            compareBy<GobelyHlsVariant> { it.height ?: 0 }.thenBy { it.bitrate ?: 0.0 },
        ) ?: sized.minByOrNull { kotlin.math.abs((it.height ?: 0) - preferredHeight) }
            ?: variants.first()
    }

    fun mediaPlan(
        content: String,
        playlistUrl: String,
        targetSeconds: Double,
        variant: GobelyHlsVariant?,
    ): GobelyHlsPlan {
        val allSegments = mutableListOf<GobelyHlsResource>()
        val selectedSegments = mutableListOf<GobelyHlsResource>()
        val auxiliary = linkedSetOf<String>()
        var pendingDuration: Double? = null
        var selectedDuration = 0.0

        for (line in lines(content)) {
            if (line.startsWith("#EXT-X-MAP:") || line.startsWith("#EXT-X-KEY:")) {
                val raw = line.substringAfter(":")
                attributes(raw)["URI"]
                    ?.takeIf { it != "NONE" }
                    ?.let { auxiliary += resolve(playlistUrl, it) }
                continue
            }
            if (line.startsWith("#EXTINF:")) {
                pendingDuration = line.removePrefix("#EXTINF:")
                    .substringBefore(",")
                    .toDoubleOrNull()
                continue
            }
            val duration = pendingDuration
            if (!line.startsWith("#") && duration != null) {
                pendingDuration = null
                val segment = GobelyHlsResource(resolve(playlistUrl, line), duration)
                allSegments += segment
                if (selectedDuration < targetSeconds) {
                    selectedSegments += segment
                    selectedDuration += duration
                }
            }
        }

        require(allSegments.isNotEmpty() && selectedSegments.isNotEmpty()) {
            "The HLS media playlist has no downloadable segments."
        }
        return GobelyHlsPlan(
            playlistUrl = playlistUrl,
            resources = auxiliary.map { GobelyHlsResource(it, null) } + selectedSegments,
            trackedUrls = (auxiliary + allSegments.map { it.url }).toList(),
            selectedHeight = variant?.height,
            selectedBitrate = variant?.bitrate,
            expectedSeconds = allSegments.sumOf { it.duration ?: 0.0 },
        )
    }

    fun rewritePlaylist(
        content: String,
        baseUrl: String,
        transform: (String) -> String,
    ): String {
        val uriAttribute = Regex("""URI="([^"]+)"""")
        return content.lineSequence().joinToString("\n") { original ->
            val line = original.trimEnd('\r')
            when {
                line.isBlank() -> line
                !line.startsWith("#") -> transform(resolve(baseUrl, line.trim()))
                line.contains("URI=\"") -> uriAttribute.replace(line) { match ->
                    """URI="${transform(resolve(baseUrl, match.groupValues[1]))}""""
                }
                else -> line
            }
        }
    }

    private fun lines(content: String): List<String> =
        content.lineSequence().map(String::trim).filter(String::isNotEmpty).toList()

    private fun attributes(content: String): Map<String, String> {
        val pieces = mutableListOf<String>()
        val current = StringBuilder()
        var quoted = false
        for (character in content) {
            if (character == '"') quoted = !quoted
            if (character == ',' && !quoted) {
                pieces += current.toString()
                current.clear()
            } else {
                current.append(character)
            }
        }
        if (current.isNotEmpty()) pieces += current.toString()
        return pieces.mapNotNull { piece ->
            val index = piece.indexOf('=')
            if (index <= 0) null
            else piece.substring(0, index) to piece.substring(index + 1).trim('"')
        }.toMap()
    }

    private fun resolve(baseUrl: String, value: String): String =
        URI(baseUrl).resolve(value).toString()
}
