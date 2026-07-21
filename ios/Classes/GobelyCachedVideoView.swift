import AVFoundation
import Flutter
import UIKit

final class GobelyCachedVideoViewFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  private let manager: GobelyMediaCacheManager

  init(messenger: FlutterBinaryMessenger, manager: GobelyMediaCacheManager) {
    self.messenger = messenger
    self.manager = manager
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    return FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    return GobelyCachedVideoView(
      frame: frame,
      viewId: viewId,
      arguments: args,
      messenger: messenger,
      manager: manager
    )
  }
}

private final class GobelyPlayerContainerView: UIView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }

  var playerLayer: AVPlayerLayer {
    return layer as! AVPlayerLayer
  }
}

final class GobelyCachedVideoView: NSObject, FlutterPlatformView {
  private let container: GobelyPlayerContainerView
  private let player: AVPlayer
  private let channel: FlutterMethodChannel
  private var isLooping: Bool
  private var endObserver: NSObjectProtocol?

  init(
    frame: CGRect,
    viewId: Int64,
    arguments args: Any?,
    messenger: FlutterBinaryMessenger,
    manager: GobelyMediaCacheManager
  ) {
    let arguments = args as? [String: Any] ?? [:]
    let assetId = arguments["assetId"] as? String ?? ""
    let rawURL = arguments["url"] as? String ?? ""
    let remoteURL = URL(string: rawURL) ?? URL(string: "https://invalid.gobely.local")!
    let asset = manager.playerAsset(assetId: assetId, remoteURL: remoteURL)
    let item = AVPlayerItem(asset: asset)

    container = GobelyPlayerContainerView(frame: frame)
    player = AVPlayer(playerItem: item)
    isLooping = arguments["isLooping"] as? Bool ?? true
    channel = FlutterMethodChannel(
      name: "com.gobely.media_cache/player/\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    container.backgroundColor = .black
    container.playerLayer.player = player
    container.playerLayer.videoGravity = .resizeAspectFill
    player.isMuted = arguments["isMuted"] as? Bool ?? false

    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: item,
      queue: .main
    ) { [weak self] _ in
      guard let self, self.isLooping else { return }
      self.player.seek(to: .zero)
      self.player.play()
    }

    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }

    if arguments["isPlaying"] as? Bool ?? true {
      player.play()
    }
  }

  func view() -> UIView {
    return container
  }

  func dispose() {
    player.pause()
    player.replaceCurrentItem(with: nil)
    channel.setMethodCallHandler(nil)
    if let endObserver {
      NotificationCenter.default.removeObserver(endObserver)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "setPlaying":
      if call.arguments as? Bool ?? false {
        player.play()
      } else {
        player.pause()
      }
      result(nil)
    case "setMuted":
      player.isMuted = call.arguments as? Bool ?? false
      result(nil)
    case "setLooping":
      isLooping = call.arguments as? Bool ?? true
      result(nil)
    case "seekToMs":
      let milliseconds = (call.arguments as? NSNumber)?.doubleValue ?? 0
      player.seek(to: CMTime(seconds: milliseconds / 1000, preferredTimescale: 600))
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  deinit {
    dispose()
  }
}
