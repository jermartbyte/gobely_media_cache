import Flutter
import Foundation
import Network

final class GobelyNetworkPolicyMonitor {
  static let shared = GobelyNetworkPolicyMonitor()

  private let lock = NSLock()
  private let monitor = NWPathMonitor()
  private let queue = DispatchQueue(label: "com.gobely.media_cache.network")
  private var latestPath: NWPath?
  private var pendingResults: [UUID: FlutterResult] = [:]

  private init() {
    monitor.pathUpdateHandler = { [weak self] path in
      guard let self else { return }
      lock.lock()
      latestPath = path
      let results = Array(pendingResults.values)
      pendingResults.removeAll()
      lock.unlock()
      let value = classification(for: path)
      DispatchQueue.main.async {
        results.forEach { $0(value) }
      }
    }
    monitor.start(queue: queue)
  }

  func snapshot(result: @escaping FlutterResult) {
    lock.lock()
    let path = latestPath
    if let path {
      lock.unlock()
      result(classification(for: path))
      return
    }
    let requestId = UUID()
    pendingResults[requestId] = result
    lock.unlock()

    queue.asyncAfter(deadline: .now() + 2) { [weak self] in
      guard let self else { return }
      lock.lock()
      let pending = pendingResults.removeValue(forKey: requestId)
      lock.unlock()
      guard let pending else { return }
      DispatchQueue.main.async { pending("offline") }
    }
  }

  private func classification(for path: NWPath) -> String {
    guard path.status == .satisfied else { return "offline" }
    if path.isConstrained { return "lowData" }
    if path.usesInterfaceType(.cellular) || path.isExpensive { return "cellular" }
    if path.usesInterfaceType(.wifi) { return "wifi" }
    return "other"
  }
}
