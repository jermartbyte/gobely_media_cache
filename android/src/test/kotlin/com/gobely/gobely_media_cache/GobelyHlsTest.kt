package com.gobely.gobely_media_cache

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

internal class GobelyHlsTest {
    private val master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
        360/playlist.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2200000,RESOLUTION=1280x720
        720/playlist.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
        1080/playlist.m3u8
    """.trimIndent()

    @Test
    fun selectsHighestVariantAtOrBelow720p() {
        val variants = GobelyHls.variants(master, "https://video.example/master.m3u8")
        val selected = GobelyHls.selectVariant(variants, 720)

        assertEquals(720, selected.height)
        assertEquals("https://video.example/720/playlist.m3u8", selected.url)
    }

    @Test
    fun selectsOnlyEnoughCompleteSegmentsForTarget() {
        val media = """
            #EXTM3U
            #EXT-X-MAP:URI="init.mp4"
            #EXTINF:6.0,
            segment-0.m4s
            #EXTINF:6.0,
            segment-1.m4s
            #EXTINF:6.0,
            segment-2.m4s
            #EXTINF:6.0,
            segment-3.m4s
        """.trimIndent()
        val plan = GobelyHls.mediaPlan(
            media,
            "https://video.example/720/playlist.m3u8",
            15.0,
            GobelyHlsVariant("unused", 720, 2_200_000.0),
        )

        assertEquals(4, plan.resources.size)
        assertEquals(3, plan.resources.count { it.duration != null })
        assertEquals(24.0, plan.expectedSeconds)
        assertEquals(720, plan.selectedHeight)
        assertTrue(plan.trackedUrls.last().endsWith("segment-3.m4s"))
    }

    @Test
    fun rewritesPlaylistUrisThroughProxyWithoutChangingTags() {
        val content = """
            #EXTM3U
            #EXT-X-KEY:METHOD=AES-128,URI="keys/key.bin"
            #EXTINF:6.0,
            segment-0.ts
        """.trimIndent()
        val rewritten = GobelyHls.rewritePlaylist(
            content,
            "https://video.example/hls/playlist.m3u8",
        ) { "local:${it}" }

        assertTrue(rewritten.contains("""URI="local:https://video.example/hls/keys/key.bin""""))
        assertTrue(rewritten.contains("local:https://video.example/hls/segment-0.ts"))
        assertFalse(rewritten.contains("\nsegment-0.ts"))
    }
}
