import Foundation

nonisolated struct AtomicDemoObject {
  let capability: String
  let source: String
  var target = ""
  var selected = false
  var phase = "未创建"
  func afterLanguageUpdate() -> AtomicDemoObject {
    var next = self
    if next.phase == "创建中" { next.phase = "未创建" }
    return next
  }
  func afterTerminal() -> AtomicDemoObject {
    var next = self
    if next.phase == "使用中" { next.phase = "可用" }
    return next
  }
  var key: String {
    target.isEmpty ? "\(capability):\(source)" : "\(capability):\(source):\(target)"
  }
  var label: String {
    target.isEmpty ? "\(capability) · \(source)" : "\(capability) · \(source) → \(target)"
  }
}
nonisolated struct AtomicDemoPcmFormat: Equatable {
  let sampleRate: Int
  let channels: Int
}
nonisolated enum AtomicDemoPolicy {
  static func pcmFormat(encoding: String?, sampleRate: Int?, channels: Int, byteCount: Int)
    -> AtomicDemoPcmFormat?
  {
    guard encoding == "pcm_s16le", let sampleRate, sampleRate > 0, (1...2).contains(channels),
      byteCount % (channels * 2) == 0
    else { return nil }
    return AtomicDemoPcmFormat(sampleRate: sampleRate, channels: channels)
  }
  static let unavailableMessage = "暂未配置此能力"
  static func supports(mode: String, capability: String) -> Bool {
    mode == "ALL" || mode == capability
  }
  static func objects(mode: String, source: String, target: String) -> [AtomicDemoObject] {
    let rows = [
      AtomicDemoObject(capability: "ASR", source: source, selected: true),
      AtomicDemoObject(capability: "ASR", source: target),
      AtomicDemoObject(capability: "MT", source: source, target: target, selected: true),
      AtomicDemoObject(capability: "MT", source: target, target: source),
      AtomicDemoObject(capability: "TTS", source: source),
      AtomicDemoObject(capability: "TTS", source: target, selected: true),
    ]
    var keys = Set<String>()
    return rows.filter {
      supports(mode: mode, capability: $0.capability) && keys.insert($0.key).inserted
    }
  }
}
nonisolated final class AtomicDemoGeneration {
  private(set) var current: UInt64 = 0
  private var closed = false
  func invalidate() { current &+= 1 }
  func accepts(_ value: UInt64) -> Bool { !closed && current == value }
  func close() {
    closed = true
    invalidate()
  }
}
nonisolated struct AtomicDemoRequestState {
  var requestId: String?
  var loading = false
  var stopping = false
  var audioFinished = false
  var busy: Bool { requestId != nil }
  func matches(_ id: String?) -> Bool { id != nil && id == requestId }
  func acceptsResult(_ id: String?) -> Bool { matches(id) && !stopping }
  func acceptsAudio(_ id: String?) -> Bool { acceptsResult(id) && !audioFinished }
  mutating func submit(_ id: String) {
    if !busy {
      requestId = id
      loading = true
      stopping = false
      audioFinished = false
    }
  }
  mutating func delivered(_ id: String?) { if acceptsResult(id) { loading = false } }
  mutating func audio(_ id: String?, isLast: Bool) {
    if acceptsAudio(id) {
      loading = false
      audioFinished = audioFinished || isLast
    }
  }
  mutating func stop() {
    if busy {
      loading = false
      stopping = true
    }
  }
  mutating func terminal(_ id: String?) { if matches(id) { self = AtomicDemoRequestState() } }
}
