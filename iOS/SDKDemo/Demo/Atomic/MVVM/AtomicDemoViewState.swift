import Foundation
import TmkTranslationSDK

struct AtomicDemoViewState {
  let mode: String
  var sourceLanguage: String
  var targetLanguage: String
  var objects: [AtomicDemoObject]
  var sourceText = ""
  var translatedText = ""
  var mtInputRejected = false
  var mtInputCharacters: Int { sourceText.unicodeScalars.count }
  var mtInputLimit: Int? { TmkAtomicMtLimits.maxInputCharacters(for: sourceLanguage) }
  var mtInputCountLabel: String { mtInputLimit.map { "\(mtInputCharacters)/\($0)" } ?? "\(mtInputCharacters)" }
  var mtInputHint: String? {
    guard let limit = mtInputLimit, mtInputRejected || mtInputCharacters > limit else { return nil }
    return "原文最多\(limit)字符，请缩短后重试"
  }
  var sourceTextRevision: UInt64 = 0
  var translatedTextRevision: UInt64 = 0
  var modelProgress = [String: AtomicDemoModelProgress]()
  var downloading = false
  var preparing = false
  var settingUp = false
  var ready = false
  var closed = false
  var updating = false
  var preparingRecognition = false
  var recording = false
  var hasRecognition = false
  var stream = true
  var translation = AtomicDemoRequestState()
  var synthesis = AtomicDemoRequestState()
  var synthesisIsSource = false
  var synthesisProgress: Float?
  var synthesisTerminal: String?
  var synthesisProgressLabel: String {
    let phase: String
    switch synthesisTerminal {
    case "succeeded": phase = "合成完成"
    case "cancelled": phase = "已取消"
    case "failed": phase = "合成失败"
    case "timed_out": phase = "合成超时"
    default:
      if synthesis.stopping { phase = "正在停止" }
      else if synthesis.audioFinished { phase = "音频输入结束" }
      else if synthesis.busy { phase = "合成中" }
      else { return "尚未合成" }
    }
    let progress = synthesisProgress.map { "\(Int($0 * 100))%" }
      ?? (synthesis.busy ? "等待进度回调" : "未提供进度")
    return "\(phase) · \(progress)"
  }

  mutating func receiveSynthesisProgress(_ value: Float?) {
    if let value, value.isFinite, (0...1).contains(value) { synthesisProgress = value }
  }
  var status = "先就绪对象，再独立测试"
  var setupBusy: Bool { downloading || preparing || settingUp || updating || objects.contains { $0.phase == "创建中" } }
  var selectedCount: Int { objects.filter { $0.selected }.count }
  var selectedReadyCount: Int { objects.filter { $0.selected && ["可用", "使用中"].contains($0.phase) }.count }
  func objectReady(_ capability: String, source: String? = nil, target: String = "") -> Bool {
    ["可用", "使用中"].contains(objectPhase(capability, source: source, target: target))
  }
  func objectPhase(_ capability: String, source: String? = nil, target: String = "") -> String {
    objects.first { $0.capability == capability && $0.source == (source ?? sourceLanguage) && $0.target == target }?.phase ?? "未配置"
  }
  var requestBusy: Bool { translation.busy || synthesis.busy }
  func supports(_ capability: String) -> Bool {
    AtomicDemoPolicy.supports(mode: mode, capability: capability)
  }
  var microphoneLabel: String {
    preparingRecognition ? "准备中 · 点击取消" : recording ? "点击停止" : hasRecognition ? "结束中…" : "点击开始"
  }
  var microphoneSymbol: String {
    preparingRecognition
      ? "xmark" : recording ? "stop.fill" : hasRecognition ? "hourglass" : "mic.fill"
  }
  var canSwap: Bool { ready && !setupBusy }
  var canUseMicrophone: Bool {
    !updating && (!supports("ASR") || preparingRecognition || recording || !hasRecognition)
  }
  var canTranslate: Bool { !updating && (!supports("MT") || !requestBusy) }
  var canSpeak: Bool { !updating && (!supports("TTS") || !requestBusy) }
}
enum AtomicDemoViewEvent {
  case prompt(String)
  case endSourceEditing
}
