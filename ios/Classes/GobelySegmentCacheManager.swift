import AVFoundation
import Flutter
import Foundation
import KTVHTTPCache

private enum GobelySegmentCacheState: String, Codable {
  case queued
  case downloading
  case partial
  case complete
  case failed
}

private struct GobelyCachedSegment: Codable {
  let url: String
  let duration: Double
}

private struct GobelySegmentCacheEntry: Codable {
  let assetId: String
  let url: String
  var state: GobelySegmentCacheState
  var targetSeconds: Double
  var loadedSeconds: Double
  var expectedSeconds: Double?
  var downloadedBytes: Int64
  var localPath: String?
  var selectedHeight: Int?
  var selectedBitrate: Double?
  var selectedPlaylistURL: String?
  var segments: [GobelyCachedSegment]
  var auxiliaryURLs: [String]
  var isPinned: Bool
  var lastAccess: TimeInterval
  var error: String?

  var dictionary: [String: Any] {
    var value: [String: Any] = [
      "assetId": assetId,
      "url": url,
      "state": state.rawValue,
      "targetSeconds": targetSeconds,
      "loadedSeconds": loadedSeconds,
      "downloadedBytes": downloadedBytes,
      "isPinned": isPinned,
      "lastAccess": lastAccess,
    ]
    if let expectedSeconds { value["expectedSeconds"] = expectedSeconds }
    if let localPath { value["localPath"] = localPath }
    if let selectedHeight { value["selectedHeight"] = selectedHeight }
    if let selectedBitrate { value["selectedBitrate"] = selectedBitrate }
    if let error { value["error"] = error }
    return value
  }
}

private struct GobelyHLSVariant {
  let url: URL
  let height: Int?
  let bitrate: Double?
}

private struct GobelyHLSResource {
  let url: URL
  let duration: Double?
}

private struct GobelyHLSPlan {
  let playlistURL: URL
  let resources: [GobelyHLSResource]
  let segments: [GobelyCachedSegment]
  let trackedURLs: [String]
  let selectedHeight: Int?
  let selectedBitrate: Double?
  let expectedSeconds: Double
}

private final class GobelySegmentCacheJob {
  let token = UUID()
  let assetId: String
  let sourceURL: URL
  let targetSeconds: Double
  let preferredHeight: Int
  var plan: GobelyHLSPlan?
  var resourceIndex = 0

  init(assetId: String, sourceURL: URL, targetSeconds: Double, preferredHeight: Int) {
    self.assetId = assetId
    self.sourceURL = sourceURL
    self.targetSeconds = targetSeconds
    self.preferredHeight = preferredHeight
  }
}

private enum GobelySegmentCacheError: LocalizedError {
  case invalidResponse(URL)
  case invalidPlaylist(URL)
  case emptyMediaPlaylist(URL)
  case proxyUnavailable(String)

  var errorDescription: String? {
    switch self {
    case let .invalidResponse(url):
      return "Invalid HTTP response for \(url.absoluteString)."
    case let .invalidPlaylist(url):
      return "Could not parse HLS playlist at \(url.absoluteString)."
    case let .emptyMediaPlaylist(url):
      return "The HLS media playlist has no playable segments at \(url.absoluteString)."
    case let .proxyUnavailable(message):
      return "Could not start the local media cache: \(message)"
    }
  }
}

/// Segment-controlled HLS cache. KTVHTTPCache owns byte storage; Gobely owns
/// rendition choice, the exact 15-second segment set, concurrency and LRU.
final class GobelyMediaCacheManager: NSObject {
  static let shared = GobelyMediaCacheManager()

  private let stateQueue = DispatchQueue(label: "com.gobely.media_cache.segment-state")
  private let metadataKey = "com.gobely.media_cache.segment-entries.v2"
  private let networkSession: URLSession

  private var entries: [String: GobelySegmentCacheEntry] = [:]
  private var jobs: [String: GobelySegmentCacheJob] = [:]
  private var networkTasks: [String: URLSessionDataTask] = [:]
  private var activeAssetIds: Set<String> = []
  private var queuedAssetIds: [String] = []
  private var restored = false
  private var maxConcurrentDownloads = 2
  private var softLimitBytes: Int64 = 450 * 1024 * 1024
  private var hardLimitBytes: Int64 = 500 * 1024 * 1024

  private override init() {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpMaximumConnectionsPerHost = 2
    configuration.timeoutIntervalForRequest = 45
    configuration.timeoutIntervalForResource = 120
    networkSession = URLSession(configuration: configuration)
    super.init()
    loadMetadata()
  }

  func restoreTasksIfNeeded() {
    stateQueue.async {
      guard !self.restored else { return }
      self.restored = true
      do {
        try self.startProxyLocked()
        self.reconcileAllEntriesLocked()
        self.saveMetadataLocked()
      } catch {
        self.markProxyFailureLocked(error)
      }
    }
  }

  func configure(arguments: Any?, result: @escaping FlutterResult) {
    guard let arguments = arguments as? [String: Any],
          let soft = (arguments["videoSoftLimitBytes"] as? NSNumber)?.int64Value,
          let hard = (arguments["videoHardLimitBytes"] as? NSNumber)?.int64Value,
          let concurrent = (arguments["maxConcurrentVideoDownloads"] as? NSNumber)?.intValue,
          soft > 0,
          hard >= soft,
          (1...2).contains(concurrent)
    else {
      complete(result, error: "invalid_configuration", message: "Invalid cache limits or concurrency.")
      return
    }

    stateQueue.async {
      do {
        self.softLimitBytes = soft
        self.hardLimitBytes = hard
        self.maxConcurrentDownloads = concurrent
        try self.startProxyLocked()
        KTVHTTPCache.cacheSetMaxCacheLength(hard)
        self.pruneLocked()
        self.startQueuedJobsLocked()
        self.complete(result, value: nil)
      } catch {
        self.complete(result, error: "proxy_start_failed", message: error.localizedDescription)
      }
    }
  }

  func prefetch(arguments: Any?, result: @escaping FlutterResult) {
    guard let arguments = arguments as? [String: Any],
          let assetId = arguments["assetId"] as? String,
          !assetId.isEmpty,
          let rawURL = arguments["url"] as? String,
          let url = URL(string: rawURL),
          isAllowedSourceURL(url),
          let target = (arguments["minimumDurationSeconds"] as? NSNumber)?.doubleValue,
          target > 0,
          let preferredHeight = (arguments["preferredHeight"] as? NSNumber)?.intValue,
          preferredHeight > 0
    else {
      complete(result, error: "invalid_request", message: "A valid asset id, HTTPS URL and duration are required.")
      return
    }

    stateQueue.async {
      do {
        try self.startProxyLocked()
      } catch {
        self.complete(result, error: "proxy_start_failed", message: error.localizedDescription)
        return
      }

      if var existing = self.entries[assetId], existing.url == rawURL {
        existing.targetSeconds = max(existing.targetSeconds, target)
        existing.lastAccess = Date().timeIntervalSince1970
        self.entries[assetId] = existing
        self.reconcileEntryLocked(assetId: assetId)
        if let ready = self.entries[assetId],
           ready.loadedSeconds >= ready.targetSeconds {
          self.saveMetadataLocked()
          self.complete(result, value: ready.dictionary)
          return
        }
      } else if self.entries[assetId] != nil {
        self.removeLocked(assetId: assetId)
      }

      if self.entries[assetId] == nil {
        self.entries[assetId] = GobelySegmentCacheEntry(
          assetId: assetId,
          url: rawURL,
          state: .queued,
          targetSeconds: target,
          loadedSeconds: 0,
          expectedSeconds: nil,
          downloadedBytes: 0,
          localPath: nil,
          selectedHeight: nil,
          selectedBitrate: nil,
          selectedPlaylistURL: nil,
          segments: [],
          auxiliaryURLs: [],
          isPinned: false,
          lastAccess: Date().timeIntervalSince1970,
          error: nil
        )
      }

      if self.jobs[assetId] == nil {
        self.jobs[assetId] = GobelySegmentCacheJob(
          assetId: assetId,
          sourceURL: url,
          targetSeconds: self.entries[assetId]?.targetSeconds ?? target,
          preferredHeight: preferredHeight
        )
      }
      self.enqueueLocked(assetId: assetId)
      self.saveMetadataLocked()
      self.complete(result, value: self.entries[assetId]?.dictionary)
    }
  }

  func status(arguments: Any?, result: @escaping FlutterResult) {
    guard let assetId = assetId(from: arguments) else {
      complete(result, error: "invalid_asset_id", message: "assetId is required.")
      return
    }
    stateQueue.async {
      self.reconcileEntryLocked(assetId: assetId)
      self.complete(result, value: self.entries[assetId]?.dictionary)
    }
  }

  func allEntries(result: @escaping FlutterResult) {
    stateQueue.async {
      self.reconcileAllEntriesLocked()
      let values = self.entries.values
        .sorted { $0.lastAccess > $1.lastAccess }
        .map(\.dictionary)
      self.complete(result, value: values)
    }
  }

  func stats(result: @escaping FlutterResult) {
    stateQueue.async {
      self.complete(result, value: [
        "totalBytes": KTVHTTPCache.cacheTotalCacheLength(),
        "softLimitBytes": self.softLimitBytes,
        "hardLimitBytes": self.hardLimitBytes,
        "activeDownloads": self.activeAssetIds.count,
        "queuedDownloads": self.queuedAssetIds.count,
        "entryCount": self.entries.count,
      ])
    }
  }

  func setPinned(arguments: Any?, result: @escaping FlutterResult) {
    guard let arguments = arguments as? [String: Any],
          let assetId = arguments["assetId"] as? String,
          let pinned = arguments["pinned"] as? Bool
    else {
      complete(result, error: "invalid_request", message: "assetId and pinned are required.")
      return
    }
    stateQueue.async {
      if var entry = self.entries[assetId] {
        entry.isPinned = pinned
        entry.lastAccess = Date().timeIntervalSince1970
        self.entries[assetId] = entry
        self.saveMetadataLocked()
      }
      self.complete(result, value: nil)
    }
  }

  func touch(arguments: Any?, result: @escaping FlutterResult) {
    guard let assetId = assetId(from: arguments) else {
      complete(result, error: "invalid_asset_id", message: "assetId is required.")
      return
    }
    stateQueue.async {
      self.touchLocked(assetId: assetId)
      self.complete(result, value: nil)
    }
  }

  func remove(arguments: Any?, result: @escaping FlutterResult) {
    guard let assetId = assetId(from: arguments) else {
      complete(result, error: "invalid_asset_id", message: "assetId is required.")
      return
    }
    stateQueue.async {
      self.removeLocked(assetId: assetId)
      self.startQueuedJobsLocked()
      self.saveMetadataLocked()
      self.complete(result, value: nil)
    }
  }

  func prune(result: @escaping FlutterResult) {
    stateQueue.async {
      self.pruneLocked()
      self.complete(result, value: nil)
    }
  }

  func playerAsset(assetId: String, remoteURL: URL) -> AVURLAsset {
    return stateQueue.sync {
      return AVURLAsset(url: playbackURLLocked(assetId: assetId, remoteURL: remoteURL))
    }
  }

  func playbackURL(arguments: Any?, result: @escaping FlutterResult) {
    guard
      let arguments = arguments as? [String: Any],
      let assetId = arguments["assetId"] as? String,
      !assetId.isEmpty,
      let rawURL = arguments["url"] as? String,
      let remoteURL = URL(string: rawURL)
    else {
      complete(result, error: "invalid_playback_url", message: "assetId and url are required.")
      return
    }

    stateQueue.async {
      let playbackURL = self.playbackURLLocked(assetId: assetId, remoteURL: remoteURL)
      self.complete(result, value: playbackURL.absoluteString)
    }
  }

  private func playbackURLLocked(assetId: String, remoteURL: URL) -> URL {
    touchLocked(assetId: assetId)
    guard (try? startProxyLocked()) != nil else { return remoteURL }
    let sourceURL = entries[assetId]
      .flatMap { $0.selectedPlaylistURL }
      .flatMap(URL.init(string:)) ?? remoteURL
    return KTVHTTPCache.proxyURL(withOriginalURL: sourceURL) ?? sourceURL
  }

  private func startProxyLocked() throws {
    if !KTVHTTPCache.proxyIsRunning() {
      do {
        try KTVHTTPCache.proxyStart()
      } catch {
        throw GobelySegmentCacheError.proxyUnavailable(error.localizedDescription)
      }
    }
    KTVHTTPCache.cacheSetMaxCacheLength(hardLimitBytes)
    excludeCacheFromBackupLocked()
  }

  private func enqueueLocked(assetId: String) {
    guard !activeAssetIds.contains(assetId), !queuedAssetIds.contains(assetId) else { return }
    queuedAssetIds.append(assetId)
    if var entry = entries[assetId] {
      entry.state = .queued
      entry.error = nil
      entries[assetId] = entry
    }
    startQueuedJobsLocked()
  }

  private func startQueuedJobsLocked() {
    while activeAssetIds.count < maxConcurrentDownloads, !queuedAssetIds.isEmpty {
      let assetId = queuedAssetIds.removeFirst()
      guard let job = jobs[assetId], var entry = entries[assetId] else { continue }
      activeAssetIds.insert(assetId)
      entry.state = .downloading
      entry.error = nil
      entries[assetId] = entry
      fetchPlaylistLocked(job: job, url: job.sourceURL, selectedVariant: nil)
    }
  }

  private func fetchPlaylistLocked(
    job: GobelySegmentCacheJob,
    url: URL,
    selectedVariant: GobelyHLSVariant?
  ) {
    fetchDataLocked(job: job, url: url, throughProxy: false) { result in
      switch result {
      case let .failure(error):
        self.failJobLocked(job: job, error: error)
      case let .success(data):
        guard let content = String(data: data, encoding: .utf8) else {
          self.failJobLocked(job: job, error: GobelySegmentCacheError.invalidPlaylist(url))
          return
        }
        let variants = self.parseVariants(content: content, baseURL: url)
        if !variants.isEmpty {
          let variant = self.selectVariant(variants, preferredHeight: job.preferredHeight)
          self.fetchPlaylistLocked(job: job, url: variant.url, selectedVariant: variant)
          return
        }
        do {
          let plan = try self.makeMediaPlan(
            content: content,
            playlistURL: url,
            targetSeconds: job.targetSeconds,
            selectedVariant: selectedVariant
          )
          job.plan = plan
          job.resourceIndex = 0
          self.applyPlanLocked(job: job, plan: plan)
          self.fetchNextResourceLocked(job: job)
        } catch {
          self.failJobLocked(job: job, error: error)
        }
      }
    }
  }

  private func fetchNextResourceLocked(job: GobelySegmentCacheJob) {
    guard let current = jobs[job.assetId], current.token == job.token,
          let plan = job.plan
    else { return }

    if job.resourceIndex >= plan.resources.count {
      finishJobLocked(job: job)
      return
    }

    let resource = plan.resources[job.resourceIndex]
    if isCompletelyCached(resource.url) {
      job.resourceIndex += 1
      updateProgressLocked(job: job)
      fetchNextResourceLocked(job: job)
      return
    }

    fetchDataLocked(job: job, url: resource.url, throughProxy: true) { result in
      switch result {
      case let .failure(error):
        self.failJobLocked(job: job, error: error)
      case .success:
        guard self.isCompletelyCached(resource.url) else {
          self.failJobLocked(
            job: job,
            error: GobelySegmentCacheError.invalidResponse(resource.url)
          )
          return
        }
        job.resourceIndex += 1
        self.updateProgressLocked(job: job)
        self.pruneLocked()
        self.fetchNextResourceLocked(job: job)
      }
    }
  }

  private func fetchDataLocked(
    job: GobelySegmentCacheJob,
    url: URL,
    throughProxy: Bool,
    completion: @escaping (Result<Data, Error>) -> Void
  ) {
    let requestURL = throughProxy
      ? (KTVHTTPCache.proxyURL(withOriginalURL: url) ?? url)
      : url
    let token = job.token
    let task = networkSession.dataTask(with: requestURL) { data, response, error in
      self.stateQueue.async {
        guard self.jobs[job.assetId]?.token == token else { return }
        self.networkTasks.removeValue(forKey: job.assetId)
        if let error {
          completion(.failure(error))
          return
        }
        guard let response = response as? HTTPURLResponse,
              (200...299).contains(response.statusCode),
              let data,
              !data.isEmpty
        else {
          completion(.failure(GobelySegmentCacheError.invalidResponse(url)))
          return
        }
        completion(.success(data))
      }
    }
    networkTasks[job.assetId] = task
    task.resume()
  }

  private func parseVariants(content: String, baseURL: URL) -> [GobelyHLSVariant] {
    let lines = playlistLines(content)
    var variants: [GobelyHLSVariant] = []
    for index in lines.indices where lines[index].hasPrefix("#EXT-X-STREAM-INF:") {
      guard let uriLine = lines[(index + 1)...].first(where: { !$0.hasPrefix("#") }),
            let url = URL(string: uriLine, relativeTo: baseURL)?.absoluteURL
      else { continue }
      let attributes = parseAttributes(String(lines[index].dropFirst("#EXT-X-STREAM-INF:".count)))
      var height: Int?
      if let resolution = attributes["RESOLUTION"] {
        let sides = resolution.split(separator: "x").compactMap { Int($0) }
        if sides.count == 2 { height = min(sides[0], sides[1]) }
      }
      let bitrate = attributes["AVERAGE-BANDWIDTH"].flatMap(Double.init)
        ?? attributes["BANDWIDTH"].flatMap(Double.init)
      variants.append(GobelyHLSVariant(url: url, height: height, bitrate: bitrate))
    }
    return variants
  }

  private func selectVariant(
    _ variants: [GobelyHLSVariant],
    preferredHeight: Int
  ) -> GobelyHLSVariant {
    let sized = variants.filter { $0.height != nil }
    let atOrBelow = sized.filter { ($0.height ?? 0) <= preferredHeight }
    if let selected = atOrBelow.max(by: {
      ($0.height ?? 0, $0.bitrate ?? 0) < ($1.height ?? 0, $1.bitrate ?? 0)
    }) {
      return selected
    }
    return sized.min(by: {
      abs(($0.height ?? 0) - preferredHeight) < abs(($1.height ?? 0) - preferredHeight)
    }) ?? variants[0]
  }

  private func makeMediaPlan(
    content: String,
    playlistURL: URL,
    targetSeconds: Double,
    selectedVariant: GobelyHLSVariant?
  ) throws -> GobelyHLSPlan {
    let lines = playlistLines(content)
    var allSegments: [GobelyCachedSegment] = []
    var selectedSegments: [GobelyCachedSegment] = []
    var resources: [GobelyHLSResource] = []
    var auxiliaryURLs: [URL] = []
    var pendingDuration: Double?
    var selectedDuration = 0.0

    for line in lines {
      if line.hasPrefix("#EXT-X-MAP:") || line.hasPrefix("#EXT-X-KEY:") {
        let prefix = line.hasPrefix("#EXT-X-MAP:") ? "#EXT-X-MAP:" : "#EXT-X-KEY:"
        let attributes = parseAttributes(String(line.dropFirst(prefix.count)))
        if let rawURI = attributes["URI"],
           rawURI != "NONE",
           let url = URL(string: rawURI, relativeTo: playlistURL)?.absoluteURL,
           !auxiliaryURLs.contains(url) {
          auxiliaryURLs.append(url)
        }
        continue
      }
      if line.hasPrefix("#EXTINF:") {
        let raw = line.dropFirst("#EXTINF:".count).split(separator: ",", maxSplits: 1)[0]
        pendingDuration = Double(raw)
        continue
      }
      guard !line.hasPrefix("#"), let duration = pendingDuration,
            let url = URL(string: line, relativeTo: playlistURL)?.absoluteURL
      else { continue }
      pendingDuration = nil
      let segment = GobelyCachedSegment(url: url.absoluteString, duration: duration)
      allSegments.append(segment)
      if selectedDuration < targetSeconds {
        selectedSegments.append(segment)
        selectedDuration += duration
      }
    }

    guard !allSegments.isEmpty, !selectedSegments.isEmpty else {
      throw GobelySegmentCacheError.emptyMediaPlaylist(playlistURL)
    }

    resources.append(contentsOf: auxiliaryURLs.map { GobelyHLSResource(url: $0, duration: nil) })
    resources.append(contentsOf: selectedSegments.compactMap { segment in
      guard let url = URL(string: segment.url) else { return nil }
      return GobelyHLSResource(url: url, duration: segment.duration)
    })

    return GobelyHLSPlan(
      playlistURL: playlistURL,
      resources: resources,
      segments: selectedSegments,
      trackedURLs: Array(
        Set(auxiliaryURLs.map(\.absoluteString) + allSegments.map(\.url))
      ),
      selectedHeight: selectedVariant?.height,
      selectedBitrate: selectedVariant?.bitrate,
      expectedSeconds: allSegments.reduce(0) { $0 + $1.duration }
    )
  }

  private func playlistLines(_ content: String) -> [String] {
    return content
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private func parseAttributes(_ content: String) -> [String: String] {
    var attributes: [String: String] = [:]
    var current = ""
    var quoted = false
    var pieces: [String] = []
    for character in content {
      if character == "\"" { quoted.toggle() }
      if character == ",", !quoted {
        pieces.append(current)
        current = ""
      } else {
        current.append(character)
      }
    }
    if !current.isEmpty { pieces.append(current) }
    for piece in pieces {
      let pair = piece.split(separator: "=", maxSplits: 1).map(String.init)
      guard pair.count == 2 else { continue }
      attributes[pair[0]] = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
    return attributes
  }

  private func applyPlanLocked(job: GobelySegmentCacheJob, plan: GobelyHLSPlan) {
    guard var entry = entries[job.assetId] else { return }
    entry.selectedPlaylistURL = plan.playlistURL.absoluteString
    entry.segments = plan.segments
    entry.auxiliaryURLs = plan.trackedURLs
    entry.selectedHeight = plan.selectedHeight
    entry.selectedBitrate = plan.selectedBitrate
    entry.expectedSeconds = plan.expectedSeconds
    entry.localPath = nil
    entries[job.assetId] = entry
    updateProgressLocked(job: job)
  }

  private func updateProgressLocked(job: GobelySegmentCacheJob) {
    guard var entry = entries[job.assetId] else { return }
    let cachedPrefix = cachedPrefixSeconds(entry.segments)
    entry.loadedSeconds = cachedPrefix
    entry.downloadedBytes = cacheBytes(for: entry)
    entries[job.assetId] = entry
    saveMetadataLocked()
  }

  private func finishJobLocked(job: GobelySegmentCacheJob) {
    guard jobs[job.assetId]?.token == job.token else { return }
    updateProgressLocked(job: job)
    if var entry = entries[job.assetId] {
      entry.state = entry.loadedSeconds + 0.001 >= (entry.expectedSeconds ?? .greatestFiniteMagnitude)
        ? .complete
        : .partial
      entry.error = nil
      entries[job.assetId] = entry
    }
    activeAssetIds.remove(job.assetId)
    jobs.removeValue(forKey: job.assetId)
    networkTasks.removeValue(forKey: job.assetId)
    pruneLocked()
    saveMetadataLocked()
    startQueuedJobsLocked()
  }

  private func failJobLocked(job: GobelySegmentCacheJob, error: Error) {
    guard jobs[job.assetId]?.token == job.token else { return }
    if var entry = entries[job.assetId] {
      entry.state = .failed
      entry.error = error.localizedDescription
      entries[job.assetId] = entry
    }
    activeAssetIds.remove(job.assetId)
    jobs.removeValue(forKey: job.assetId)
    networkTasks.removeValue(forKey: job.assetId)
    saveMetadataLocked()
    startQueuedJobsLocked()
  }

  private func reconcileAllEntriesLocked() {
    for assetId in Array(entries.keys) {
      reconcileEntryLocked(assetId: assetId)
    }
  }

  private func reconcileEntryLocked(assetId: String) {
    guard var entry = entries[assetId], !activeAssetIds.contains(assetId) else { return }
    entry.loadedSeconds = cachedPrefixSeconds(entry.segments)
    entry.downloadedBytes = cacheBytes(for: entry)
    let coversExpectedDuration = entry.expectedSeconds.map {
      entry.loadedSeconds + 0.001 >= $0
    } ?? false
    if entry.loadedSeconds >= entry.targetSeconds || coversExpectedDuration {
      entry.state = coversExpectedDuration ? .complete : .partial
      entry.error = nil
    } else if entry.state == .partial || entry.state == .complete || entry.state == .downloading {
      entry.state = .queued
    }
    entries[assetId] = entry
  }

  private func cachedPrefixSeconds(_ segments: [GobelyCachedSegment]) -> Double {
    var seconds = 0.0
    for segment in segments {
      guard let url = URL(string: segment.url), isCompletelyCached(url) else { break }
      seconds += segment.duration
    }
    return seconds
  }

  private func isCompletelyCached(_ url: URL) -> Bool {
    guard let item = KTVHTTPCache.cacheCacheItem(with: url) else { return false }
    return item.totalLength > 0 && item.cacheLength >= item.totalLength
  }

  private func cacheBytes(for entry: GobelySegmentCacheEntry) -> Int64 {
    let urls = Set(entry.segments.map(\.url) + entry.auxiliaryURLs)
    return urls.reduce(Int64(0)) { total, rawURL in
      guard let url = URL(string: rawURL) else { return total }
      let cacheLength = KTVHTTPCache.cacheCacheItem(with: url)?.cacheLength ?? 0
      return total + max(0, cacheLength)
    }
  }

  private func pruneLocked() {
    var total = KTVHTTPCache.cacheTotalCacheLength()
    guard total > softLimitBytes else { return }
    let candidates = entries.values
      .filter { !$0.isPinned && !activeAssetIds.contains($0.assetId) }
      .sorted { $0.lastAccess < $1.lastAccess }
    for entry in candidates where total > softLimitBytes {
      removeLocked(assetId: entry.assetId)
      total = KTVHTTPCache.cacheTotalCacheLength()
    }
    saveMetadataLocked()
  }

  private func removeLocked(assetId: String) {
    activeAssetIds.remove(assetId)
    queuedAssetIds.removeAll { $0 == assetId }
    networkTasks.removeValue(forKey: assetId)?.cancel()
    jobs.removeValue(forKey: assetId)
    guard let entry = entries.removeValue(forKey: assetId) else { return }
    let urls = Set(
      entry.segments.map(\.url)
        + entry.auxiliaryURLs
        + [entry.selectedPlaylistURL, entry.url].compactMap { $0 }
    )
    for rawURL in urls {
      if let url = URL(string: rawURL) {
        KTVHTTPCache.cacheDelete(with: url)
      }
    }
  }

  private func touchLocked(assetId: String) {
    guard var entry = entries[assetId] else { return }
    entry.lastAccess = Date().timeIntervalSince1970
    entries[assetId] = entry
    saveMetadataLocked()
  }

  private func markProxyFailureLocked(_ error: Error) {
    for assetId in entries.keys {
      guard var entry = entries[assetId] else { continue }
      entry.state = .failed
      entry.error = error.localizedDescription
      entries[assetId] = entry
    }
    saveMetadataLocked()
  }

  private func excludeCacheFromBackupLocked() {
    guard let documentsURL = FileManager.default.urls(
      for: .documentDirectory,
      in: .userDomainMask
    ).first else { return }
    var cacheURL = documentsURL.appendingPathComponent("KTVHTTPCache", isDirectory: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? cacheURL.setResourceValues(values)
  }

  private func assetId(from arguments: Any?) -> String? {
    guard let arguments = arguments as? [String: Any],
          let assetId = arguments["assetId"] as? String,
          !assetId.isEmpty
    else { return nil }
    return assetId
  }

  private func isAllowedSourceURL(_ url: URL) -> Bool {
    if url.scheme?.lowercased() == "https" { return true }
    guard url.scheme?.lowercased() == "http",
          let host = url.host?.lowercased()
    else { return false }
    return host == "localhost" || host == "127.0.0.1" || host == "::1"
  }

  private func loadMetadata() {
    guard let data = UserDefaults.standard.data(forKey: metadataKey),
          let decoded = try? JSONDecoder().decode([GobelySegmentCacheEntry].self, from: data)
    else { return }
    entries = Dictionary(uniqueKeysWithValues: decoded.map { ($0.assetId, $0) })
  }

  private func saveMetadataLocked() {
    guard let data = try? JSONEncoder().encode(Array(entries.values)) else { return }
    UserDefaults.standard.set(data, forKey: metadataKey)
  }

  private func complete(_ result: @escaping FlutterResult, value: Any?) {
    DispatchQueue.main.async { result(value) }
  }

  private func complete(
    _ result: @escaping FlutterResult,
    error code: String,
    message: String
  ) {
    DispatchQueue.main.async {
      result(FlutterError(code: code, message: message, details: nil))
    }
  }
}
