import Flutter
import UIKit

public final class GobelyMediaCachePlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let manager = GobelyMediaCacheManager.shared
    manager.restoreTasksIfNeeded()

    let channel = FlutterMethodChannel(
      name: "com.gobely.media_cache",
      binaryMessenger: registrar.messenger()
    )
    let instance = GobelyMediaCachePlugin(manager: manager)
    registrar.addMethodCallDelegate(instance, channel: channel)

    registrar.register(
      GobelyCachedVideoViewFactory(
        messenger: registrar.messenger(),
        manager: manager
      ),
      withId: "com.gobely.media_cache/player"
    )
  }

  private let manager: GobelyMediaCacheManager

  private init(manager: GobelyMediaCacheManager) {
    self.manager = manager
    super.init()
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "configure":
      manager.configure(arguments: call.arguments, result: result)
    case "prefetchVideo":
      manager.prefetch(arguments: call.arguments, result: result)
    case "status":
      manager.status(arguments: call.arguments, result: result)
    case "entries":
      manager.allEntries(result: result)
    case "stats":
      manager.stats(result: result)
    case "networkClass":
      GobelyNetworkPolicyMonitor.shared.snapshot(result: result)
    case "playbackUrl":
      manager.playbackURL(arguments: call.arguments, result: result)
    case "setPinned":
      manager.setPinned(arguments: call.arguments, result: result)
    case "touch":
      manager.touch(arguments: call.arguments, result: result)
    case "remove":
      manager.remove(arguments: call.arguments, result: result)
    case "prune":
      manager.prune(result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
