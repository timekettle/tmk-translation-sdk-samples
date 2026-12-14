import Foundation
import TmkTranslationSDK

/// Package-derived display state; object lifecycle remains independent from model readiness.
nonisolated struct AtomicDemoModelProgress: Equatable {
  enum Phase: String { case notChecked, pending, downloading, unzipping, ready, failed, cancelled }
  var phase: Phase = .notChecked
  var fraction: Double?
  var active = false
  var percentage: String { fraction.map { "\(Int(($0 * 100).rounded(.down)))%" } ?? "—%" }
  var label: String {
    switch phase {
    case .notChecked: return "未检查"
    case .pending: return "待下载"
    case .downloading: return "下载中"
    case .unzipping: return "解压中"
    case .ready: return "模型就绪"
    case .failed: return "下载失败，可重试"
    case .cancelled: return "已取消，可重试"
    }
  }
  static func aggregate(_ packages: [TmkOfflineModelPackageInfo], active: Bool) -> Self {
    guard !packages.isEmpty else { return Self() }
    if packages.allSatisfy({ $0.state == .ready }) {
      return Self(phase: .ready, fraction: 1)
    }
    let phase: Phase
    if packages.contains(where: { $0.state == .failed }) { phase = .failed }
    else if packages.contains(where: { $0.state == .cancelled }) { phase = .cancelled }
    else if packages.contains(where: { $0.state == .downloading }) { phase = .downloading }
    else if packages.contains(where: { $0.state == .unzipping }) { phase = .unzipping }
    else { phase = .pending }
    let fraction: Double?
    if phase == .unzipping {
      fraction = min(0.99, packages.reduce(0.0) { partial, package in
        partial + (package.state == .ready ? 1 : package.state == .unzipping
          ? (package.unzipProgress.isFinite ? min(1, max(0, package.unzipProgress)) : 0) : 0)
      } / Double(packages.count))
    } else if packages.contains(where: { $0.state != .ready && $0.totalBytes <= 0 }) {
      fraction = nil
    } else {
      let total = packages.reduce(0.0) { $0 + Double(max(0, $1.totalBytes)) }
      let done = packages.reduce(0.0) { partial, package in
        partial + (package.state == .ready ? Double(max(0, package.totalBytes))
          : Double(min(max(0, package.downloadedBytes), max(0, package.totalBytes))))
      }
      fraction = total > 0 ? min(0.99, done / total) : nil
    }
    return Self(phase: phase, fraction: fraction,
      active: active && (phase == .downloading || phase == .unzipping))
  }
}

/// Each row's dependencies come from the SDK's exact scope query, including shared packages.
nonisolated struct AtomicDemoModelProgressMapper {
  private(set) var dependencies: [String: Set<String>] = [:]
  private var packages: [String: TmkOfflineModelPackageInfo] = [:]
  private var activeKeys = Set<String>()
  private var batchKeys = Set<String>()
  private var selectedKeys = Set<String>()
  private var terminal: AtomicDemoModelProgress.Phase?

  static func scope(_ rows: [AtomicDemoObject]) -> TmkOfflineCapabilityScope {
    TmkOfflineCapabilityScope(
      asrCodes: Set(rows.filter { $0.capability == "ASR" }.map { $0.source }),
      mtPairs: Set(rows.filter { $0.capability == "MT" }.map {
        TmkOfflineLanguagePair(sourceCode: $0.source, targetCode: $0.target)
      }),
      ttsCodes: Set(rows.filter { $0.capability == "TTS" }.map { $0.source }))
  }
  mutating func start(selectedKeys: Set<String>) {
    self.selectedKeys = selectedKeys
    terminal = nil
    batchKeys = selectedKeys.reduce(into: Set<String>()) { $0.formUnion(dependencies[$1] ?? []) }
    activeKeys = batchKeys
  }
  mutating func begin(_ rows: [String: [TmkOfflineModelPackageInfo]], selectedKeys: Set<String>) {
    dependencies = rows.mapValues { Set($0.map { $0.packageKey }) }
    packages = [:]
    start(selectedKeys: selectedKeys)
    for row in rows.values { receive(row) }
  }
  mutating func receive(_ snapshot: [TmkOfflineModelPackageInfo]) {
    for package in snapshot where packages[package.packageKey]?.state != .ready {
      packages[package.packageKey] = package
    }
  }
  mutating func refresh(_ rows: [String: [TmkOfflineModelPackageInfo]]) {
    for (key, values) in rows {
      dependencies[key] = Set(values.map { $0.packageKey })
      for package in values { packages[package.packageKey] = package }
    }
  }
  mutating func finish(_ phase: AtomicDemoModelProgress.Phase?) {
    terminal = phase
    activeKeys = []
    guard phase == .failed || phase == .cancelled else { return }
    for key in batchKeys {
      guard let previous = packages[key], previous.state != .ready else { continue }
      packages[key] = TmkOfflineModelPackageInfo(packageKey: previous.packageKey,
        type: previous.type, name: previous.name, state: phase == .failed ? .failed : .cancelled,
        index: previous.index, total: previous.total, downloadedBytes: previous.downloadedBytes,
        totalBytes: previous.totalBytes, unzipProgress: previous.unzipProgress,
        localDirectory: previous.localDirectory)
    }
  }
  func progress() -> [String: AtomicDemoModelProgress] {
    Dictionary(uniqueKeysWithValues: Set(dependencies.keys).union(selectedKeys).map { rowKey in
      let keys = dependencies[rowKey] ?? []
      let items = keys.compactMap { packages[$0] }
      var value = AtomicDemoModelProgress.aggregate(items, active: !keys.isDisjoint(with: activeKeys))
      // Unselected rows inherit only actual shared package failures, never the batch label.
      if let terminal, value.phase != .ready, selectedKeys.contains(rowKey) {
        value.phase = terminal
        value.active = false
      }
      return (rowKey, value)
    })
  }
}
