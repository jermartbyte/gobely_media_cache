package com.gobely.gobely_media_cache

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result

/** GobelyMediaCachePlugin */
class GobelyMediaCachePlugin :
    FlutterPlugin,
    MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var manager: GobelyMediaCacheManager

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        manager = GobelyMediaCacheManager(flutterPluginBinding.applicationContext)
        channel = MethodChannel(
            flutterPluginBinding.binaryMessenger,
            "com.gobely.media_cache",
        )
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(
        call: MethodCall,
        result: Result
    ) {
        try {
            when (call.method) {
                "getPlatformVersion" ->
                    result.success("Android ${android.os.Build.VERSION.RELEASE}")
                "configure" -> {
                    manager.configure(
                        call.long("videoSoftLimitBytes"),
                        call.long("videoHardLimitBytes"),
                        call.int("maxConcurrentVideoDownloads"),
                    )
                    result.success(null)
                }
                "prefetchVideo" -> result.success(
                    manager.prefetch(
                        call.string("assetId"),
                        call.string("url"),
                        call.double("minimumDurationSeconds"),
                        call.int("preferredHeight"),
                    ),
                )
                "status" -> result.success(manager.status(call.string("assetId")))
                "entries" -> result.success(manager.entries())
                "stats" -> result.success(manager.stats())
                "networkClass" -> result.success(manager.networkClass())
                "playbackUrl" -> result.success(
                    manager.playbackUrl(call.string("assetId"), call.string("url")),
                )
                "setPinned" -> {
                    manager.setPinned(call.string("assetId"), call.boolean("pinned"))
                    result.success(null)
                }
                "touch" -> {
                    manager.touch(call.string("assetId"))
                    result.success(null)
                }
                "remove" -> {
                    manager.remove(call.string("assetId"))
                    result.success(null)
                }
                "prune" -> {
                    manager.prune()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: Throwable) {
            result.error(
                "gobely_media_cache_${call.method}",
                error.message ?: error.javaClass.simpleName,
                null,
            )
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }
}

private fun MethodCall.value(name: String): Any =
    argument<Any>(name) ?: error("$name is required.")

private fun MethodCall.string(name: String): String =
    (value(name) as? String)?.takeIf(String::isNotBlank)
        ?: error("$name must be a non-empty String.")

private fun MethodCall.long(name: String): Long =
    (value(name) as? Number)?.toLong() ?: error("$name must be a number.")

private fun MethodCall.int(name: String): Int =
    (value(name) as? Number)?.toInt() ?: error("$name must be a number.")

private fun MethodCall.double(name: String): Double =
    (value(name) as? Number)?.toDouble() ?: error("$name must be a number.")

private fun MethodCall.boolean(name: String): Boolean =
    value(name) as? Boolean ?: error("$name must be a bool.")
