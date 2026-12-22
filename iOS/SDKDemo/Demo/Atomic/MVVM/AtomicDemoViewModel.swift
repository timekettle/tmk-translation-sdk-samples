import AVFoundation
import Combine
import Foundation
import TmkTranslationSDK

/// UI state and app audio; SDK Channel owns all native capability objects.
final class AtomicDemoViewModel: ObservableObject, TmkTranslationListener {
  // Audio/Channel cleanup is explicit in close(). Avoid Swift's isolated-deinit back-deploy
  // trampoline: this toolchain/runtime pair crashes inside TaskLocal::StopLookupScope there.
  nonisolated deinit {}
  @Published private(set) var state: AtomicDemoViewState
  let event = PassthroughSubject<AtomicDemoViewEvent, Never>()
  private let mode: TmkAtomicMode
  private let environment: AtomicDemoEnvironment
  private let useRoom: Bool
  private let prepareEnvironment: ((TmkOfflineCapabilityScope, @escaping (Result<TmkTranslationChannel, Error>) -> Void) -> Void)?
  private let createCapability: ((TmkTranslationChannel, AtomicDemoObject) throws -> AnyObject)?
  typealias LanguageUpdater = (TmkTranslationChannel, String, String,
    @escaping (Result<Void, TmkTranslationError>) -> Void) -> TmkSDKCancellable?
  private let updateLanguages: LanguageUpdater
  private let generation = AtomicDemoGeneration()
  private let preparationGeneration = AtomicDemoGeneration()
  private let modelRefreshGeneration = AtomicDemoGeneration()
  private let modelServices: AtomicDemoModelServices
  private var pendingCreationKeys = [String]()
  private var preparationRows = [AtomicDemoObject]()
  private var modelProgress = AtomicDemoModelProgressMapper()
  private let recordingGeneration = AtomicDemoGeneration()
  private var channel: TmkTranslationChannel?
  private var room: TmkTranslationRoom?
  private var creation: TmkSDKCancellable?
  private var roomCreation: TmkSDKCancellable?
  private var languageUpdate: TmkSDKCancellable?
  private var asrObjects = [String: TmkAtomicAsr]()
  private var mtObjects = [String: TmkAtomicMt]()
  private var ttsObjects = [String: TmkAtomicTts]()
  private var recognition: TmkAtomicRequest?
  private var recognitionObject: TmkAtomicAsr?
  private var recognitionKey: String?
  private var translation: TmkAtomicRequest?
  private var translationKey: String?
  private var synthesis: TmkAtomicRequest?
  private var synthesisObject: TmkAtomicTts?
  private var synthesisKey: String?
  private var wantsRecording = false
  private var playbackRequestId: String?
  private var playbackFormat: AVAudioFormat?
  private var recorder: AtomicDemoRecorder { environment.recorder }
  private var player: AtomicDemoPlayer { environment.player }
  private var modelRoot: String {
    FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("tmkOfflineModel").path
  }
  init(
    mode: TmkAtomicMode, source: String, target: String, useRoom: Bool = false,
    environment: AtomicDemoEnvironment = .live(),
    asrObjects: [String: TmkAtomicAsr] = [:],
    prepareEnvironment: ((TmkOfflineCapabilityScope, @escaping (Result<TmkTranslationChannel, Error>) -> Void) -> Void)? = nil,
    createCapability: ((TmkTranslationChannel, AtomicDemoObject) throws -> AnyObject)? = nil,
    modelServices: AtomicDemoModelServices = .live,
    updateLanguages: @escaping LanguageUpdater = { channel, source, target, completion in
      channel.updateLanguages(sourceLang: source, targetLang: target, completion: completion)
    }
  ) {
    self.modelServices = modelServices
    self.updateLanguages = updateLanguages
    self.prepareEnvironment = prepareEnvironment
    self.createCapability = createCapability
    self.mode = mode
    self.environment = environment
    self.asrObjects = asrObjects
    self.useRoom = useRoom
    let name = String(describing: mode).uppercased()
    state = AtomicDemoViewState(
      mode: name, sourceLanguage: source, targetLanguage: target,
      objects: AtomicDemoPolicy.objects(mode: name, source: source, target: target))
    player.onError = { [weak self] error in
      guard let self, !self.state.closed else { return }
      self.stopSpeech()
      self.showError(error.localizedDescription)
    }
  }
  private func showError(_ message: String) {
    guard !state.closed else { return }
    state.status = message
    event.send(.prompt(message))
  }
  func setSourceText(_ text: String) {
    if !state.requestBusy && !state.hasRecognition {
      state.sourceText = text
      if state.mtInputRejected { state.status = "原文已更新，可重试翻译" }
      state.mtInputRejected = false
    }
  }
  private func setSourceDisplay(_ text: String) {
    state.sourceText = text
    state.mtInputRejected = false
    state.sourceTextRevision &+= 1
  }
  private func setTranslatedDisplay(_ text: String) {
    state.translatedText = text
    state.translatedTextRevision &+= 1
  }
  func setStream(_ value: Bool) { if !state.synthesis.busy { state.stream = value } }
  func selectObject(key: String, selected: Bool) {
    guard !state.closed, !state.setupBusy,
      let i = state.objects.firstIndex(where: { $0.key == key })
    else { return }
    state.objects[i].selected = selected
  }
  private func phase(_ key: String?, _ value: String) {
    guard !state.closed, let key, let i = state.objects.firstIndex(where: { $0.key == key }) else {
      return
    }
    state.objects[i].phase = value
  }
  private func selectedRows() -> [AtomicDemoObject]? {
    let selected = state.objects.filter { $0.selected }
    guard !selected.isEmpty else {
      showError("请至少选择一个能力对象")
      return nil
    }
    return selected
  }
  func readySelected() {
    guard let rows = selectedRows() else { return }
    prepareRows(rows, createKeys: rows.map { $0.key })
  }

  private func finishPreparation(token: UInt64) {
    guard preparationGeneration.accepts(token), !state.closed else { return }
    state.preparing = false
    state.status = "运行环境已就绪，请创建需要的对象"
    guard state.settingUp, let parent = channel else {
      preparationGeneration.invalidate()
      return
    }
    createNextSelected(pendingCreationKeys, index: 0, parent: parent, token: token)
  }
  private func createNextSelected(_ keys: [String], index: Int,
                                  parent: TmkTranslationChannel, token: UInt64) {
    guard preparationGeneration.accepts(token), !state.closed, channel === parent else { return }
    guard index < keys.count else {
      let ready = state.objects.filter { keys.contains($0.key) && ["可用", "使用中"].contains($0.phase) }.count
      state.settingUp = false
      pendingCreationKeys = []
      preparationGeneration.invalidate()
      state.status = ready == keys.count ? "\(ready)/\(keys.count) 项已可用，可独立测试"
        : "\(ready)/\(keys.count) 项可用；失败项可单独重试"
      return
    }
    guard let row = state.objects.first(where: { $0.key == keys[index] }) else { return }
    if ["可用", "使用中"].contains(row.phase) {
      createNextSelected(keys, index: index + 1, parent: parent, token: token)
      return
    }
    state.status = "正在创建 \(row.label)（\(index + 1)/\(keys.count)）"
    createObjectInternal(key: row.key) { [weak self] in
      self?.createNextSelected(keys, index: index + 1, parent: parent, token: token)
    }
  }
  func prepare() {
    guard let rows = selectedRows() else { return }
    prepareRows(rows, createKeys: [])
  }
  private func preparationFailed(_ error: Error, token: UInt64) {
    guard preparationGeneration.accepts(token), !state.closed else { return }
    preparationGeneration.invalidate()
    state.preparing = false
    state.settingUp = false
    pendingCreationKeys = []
    showError(error.localizedDescription)
  }
  private func prepareRows(_ rows: [AtomicDemoObject], createKeys: [String]) {
    guard !state.closed, !state.setupBusy else { return }
    preparationGeneration.invalidate()
    let token = preparationGeneration.current
    let scope = AtomicDemoModelProgressMapper.scope(rows)
    pendingCreationKeys = createKeys
    preparationRows = rows
    state.preparing = true
    state.settingUp = !createKeys.isEmpty
    state.status = "正在验证对象授权…"
    // The app initializes the SDK at launch; this operation validates its precise capability scope.
    if let prepareEnvironment {
      prepareEnvironment(scope) { [weak self] result in
        guard let self, self.preparationGeneration.accepts(token), !self.state.closed else {
          if case .success(let channel) = result { channel.release() }
          return
        }
        switch result {
        case .success(let channel):
          if self.channel == nil { self.channel = channel }
          self.state.ready = true
          self.finishPreparation(token: token)
        case .failure(let error): self.preparationFailed(error, token: token)
        }
      }
      return
    }
    modelServices.verify(scope) { [weak self] result in
      guard let self, self.preparationGeneration.accepts(token), !self.state.closed else { return }
      switch result {
      case .success: self.checkModels(scope, token: token)
      case .failure(let error): self.preparationFailed(error, token: token)
      }
    }
  }
  private func checkModels(_ scope: TmkOfflineCapabilityScope, token: UInt64) {
    let root = modelRoot
    let packages = modelServices.packages
    let rows = preparationRows
    AtomicDemoExecutionContext.shared.preparation.async { [weak self] in
      let result = Result {
        let required = try packages(scope, root)
        let rowPackages = try Dictionary(uniqueKeysWithValues: rows.map { row in
          (row.key, rows.count == 1 ? required : try packages(AtomicDemoModelProgressMapper.scope([row]), root))
        })
        return (required, rowPackages)
      }
      DispatchQueue.main.async { [weak self] in
        guard let self, self.preparationGeneration.accepts(token), !self.state.closed else { return }
        switch result {
        case .success(let (packages, rows)):
          self.modelProgress.refresh(rows)
          for (key, values) in rows {
            self.state.modelProgress[key] = AtomicDemoModelProgress.aggregate(values, active: false)
          }
          if !packages.isEmpty && packages.allSatisfy({ $0.state == .ready }) {
            if self.channel != nil { self.finishPreparation(token: token) }
            else if self.useRoom { self.createRoom(token: token) }
            else { self.createChannel(token: token) }
          } else {
            self.preparationFailed(NSError(domain: "AtomicDemo.Models", code: 1, userInfo: [
              NSLocalizedDescriptionKey: "对象缺少模型，请在对象管理中下载所需模型后重试创建"]), token: token)
          }
        case .failure(let error): self.preparationFailed(error, token: token)
        }
      }
    }
  }

  private var downloadListener: AtomicDemoDownloadListener?
  private var downloadStarted = false
  private var downloadCompleting = false
  private var downloadSelectedKeys = Set<String>()
  func refreshModelStatuses() {
    guard !state.closed else { return }
    modelRefreshGeneration.invalidate()
    guard !state.setupBusy else { return }
    let refreshToken = modelRefreshGeneration.current
    let preparationToken = preparationGeneration.current
    let businessToken = generation.current
    let source = state.sourceLanguage
    let target = state.targetLanguage
    let rows = state.objects
    let rowKeys = rows.map { $0.key }
    let root = modelRoot
    let query = modelServices.packages
    AtomicDemoExecutionContext.shared.preparation.async { [weak self] in
      let result = Result {
        try Dictionary(uniqueKeysWithValues: rows.map { row in
          (row.key, try query(AtomicDemoModelProgressMapper.scope([row]), root))
        })
      }
      DispatchQueue.main.async { [weak self] in
        guard let self, !self.state.closed, !self.state.setupBusy,
          self.modelRefreshGeneration.accepts(refreshToken),
          self.preparationGeneration.accepts(preparationToken), self.generation.accepts(businessToken),
          self.state.sourceLanguage == source, self.state.targetLanguage == target,
          self.state.objects.map({ $0.key }) == rowKeys else { return }
        switch result {
        case .success(let rows):
          var fresh = AtomicDemoModelProgressMapper()
          fresh.begin(rows, selectedKeys: [])
          self.modelProgress = fresh
          self.state.modelProgress = fresh.progress()
        case .failure(let error): self.showError("本地模型检查失败：\(error.localizedDescription)")
        }
      }
    }
  }
  func cancelModelStatusRefresh() { modelRefreshGeneration.invalidate() }

  func downloadModels() {
    guard !state.closed, !state.setupBusy, let rows = selectedRows() else { return }
    preparationGeneration.invalidate()
    let token = preparationGeneration.current
    let scope = AtomicDemoModelProgressMapper.scope(rows)
    downloadSelectedKeys = Set(rows.map { $0.key })
    downloadCompleting = false
    modelProgress.start(selectedKeys: downloadSelectedKeys)
    state.modelProgress = modelProgress.progress()
    state.downloading = true
    state.status = "正在验证所选模型授权…"
    modelServices.verify(scope) { [weak self] result in
      guard let self, self.preparationGeneration.accepts(token), !self.state.closed else { return }
      switch result {
      case .success:
        self.queryRowPackages(token: token) { [weak self] result in
          guard let self else { return }
          switch result {
          case .success(let packages):
            self.modelProgress.begin(packages, selectedKeys: Set(rows.map { $0.key }))
            self.state.modelProgress = self.modelProgress.progress()
            self.download(scope, token: token)
          case .failure(let error): self.finishDownload(error: error, token: token)
          }
        }
      case .failure(let error): self.finishDownload(error: error, token: token)
      }
    }
  }
  private func queryRowPackages(token: UInt64,
    completion: @escaping (Result<[String: [TmkOfflineModelPackageInfo]], Error>) -> Void) {
    let rows = state.objects
    let root = modelRoot
    let query = modelServices.packages
    AtomicDemoExecutionContext.shared.preparation.async { [weak self] in
      let result = Result {
        try Dictionary(uniqueKeysWithValues: rows.map { row in
          (row.key, try query(AtomicDemoModelProgressMapper.scope([row]), root))
        })
      }
      DispatchQueue.main.async { [weak self] in
        guard let self, self.preparationGeneration.accepts(token), !self.state.closed else { return }
        completion(result)
      }
    }
  }
  private func download(_ scope: TmkOfflineCapabilityScope, token: UInt64) {
    state.status = "正在下载所选模型，各对象显示各自进度"
    let listener = AtomicDemoDownloadListener(
      onPackages: { [weak self] packages in
        guard let self, self.preparationGeneration.accepts(token), !self.state.closed else { return }
        self.modelProgress.receive(packages)
        self.state.modelProgress = self.modelProgress.progress()
      },
      onReady: { [weak self] in
        guard let self, self.preparationGeneration.accepts(token), !self.state.closed,
          !self.downloadCompleting else { return }
        self.downloadCompleting = true
        self.downloadStarted = false
        self.queryRowPackages(token: token) { [weak self] result in
          guard let self else { return }
          switch result {
          case .success(let rows):
            self.modelProgress.refresh(rows)
            let ready = self.downloadSelectedKeys.allSatisfy { key in
              guard let packages = rows[key], !packages.isEmpty else { return false }
              return packages.allSatisfy { $0.state == .ready }
            }
            let error = ready ? nil : NSError(domain: "AtomicDemo.Models", code: 2,
              userInfo: [NSLocalizedDescriptionKey: "模型尚未就绪，请重试下载"])
            self.finishDownload(error: error, token: token)
          case .failure(let error): self.finishDownload(error: error, token: token)
          }
        }
      },
      onCancelled: { [weak self] in self?.finishDownload(error: nil, cancelled: true, token: token) },
      onError: { [weak self] error in self?.finishDownload(error: error, token: token) })
    downloadListener = listener
    downloadStarted = true
    modelServices.download(scope, modelRoot, listener)
  }
  func cancelDownload() {
    guard state.downloading, !state.closed else { return }
    let token = preparationGeneration.current
    let shouldCancel = downloadStarted
    finishDownload(error: nil, cancelled: true, token: token)
    if shouldCancel { modelServices.cancelDownload() }
  }
  private func finishDownload(error: Error?, cancelled: Bool = false, token: UInt64) {
    guard preparationGeneration.accepts(token), !state.closed else { return }
    preparationGeneration.invalidate()
    downloadListener = nil
    downloadStarted = false
    state.downloading = false
    modelProgress.finish(cancelled ? .cancelled : error == nil ? nil : .failed)
    state.modelProgress = modelProgress.progress()
    if let error { showError(error.localizedDescription) }
    else { state.status = cancelled ? "下载已取消，可重试" : "模型状态已刷新；可创建对象或一键就绪" }
  }
  private func createRoom(token: UInt64) {
    let options = TmkTranslationRoomConfig(
      mode: .offline, sourceLang: state.sourceLanguage, targetLang: state.targetLanguage,
      channelScenario: .atomic)
    roomCreation = modelServices.createRoom(options) {
      [weak self] result in
      guard let self, self.preparationGeneration.accepts(token) else { return }
      switch result {
      case .success(let room):
        self.room = room
        self.createChannel(token: token)
      case .failure(let error):
        self.preparationFailed(error, token: token)
      }
    }
  }
  private func createChannel(token: UInt64) {
    let builder = TmkTranslationChannelConfig.Builder().setMode(.offline).setScenario(.atomic)
      .setSourceLang(state.sourceLanguage).setTargetLang(state.targetLanguage).setAtomicConfig(
        TmkAtomicConfig(mode: mode)
      )
      .setAtomicExecutionContext(AtomicDemoExecutionContext.shared).setModelRootDirectory(modelRoot)
      .setSampleRate(16000).setChannelNum(1)
    if let room { _ = builder.setRoom(room) }
    creation = modelServices.createChannel(builder.build(), self) {
      [weak self] result in
      guard let self, self.preparationGeneration.accepts(token) else {
        if case .success(let channel) = result { channel.release() }
        return
      }
      self.creation = nil
      self.state.preparing = false
      switch result {
      case .success(let channel):
        self.channel = channel
        self.state.ready = true
        self.finishPreparation(token: token)
      case .failure(let error):
        self.preparationFailed(error, token: token)
      }
    }
  }
  func createObject(key: String) {
    guard !state.closed, !state.setupBusy,
      let row = state.objects.first(where: { $0.key == key }),
      !["创建中", "可用", "使用中"].contains(row.phase) else { return }
    prepareRows([row], createKeys: [key])
  }
  private func createObjectInternal(key: String, completion: (() -> Void)? = nil) {
    guard let parent = channel else {
      showError("请先准备所选模型并创建 Channel")
      return
    }
    guard let row = state.objects.first(where: { $0.key == key }),
      !["创建中", "可用", "使用中"].contains(row.phase)
    else { return }
    let token = generation.current
    phase(key, "创建中")
    let createCapability = self.createCapability
    AtomicDemoExecutionContext.shared.preparation.async { [weak self] in
      let result: Result<AnyObject, Error> = Result {
        if let createCapability { return try createCapability(parent, row) }
        switch row.capability {
        case "ASR": return try parent.createAsr(code: row.source)
        case "MT": return try parent.createMt(sourceCode: row.source, targetCode: row.target)
        default: return try parent.createTts(code: row.source)
        }
      }
      DispatchQueue.main.async { [weak self] in
        guard let self, self.generation.accepts(token), self.channel === parent else { return }
        switch result {
        case .success(let value):
          if let asr = value as? TmkAtomicAsr {
            self.asrObjects[key] = asr
          } else if let mt = value as? TmkAtomicMt {
            self.mtObjects[key] = mt
          } else if let tts = value as? TmkAtomicTts {
            self.ttsObjects[key] = tts
          }
          self.phase(key, "可用")
        case .failure(let error):
          self.phase(key, "失败")
          self.showError(error.localizedDescription)
        }
        completion?()
      }
    }
  }
  func destroyObject(key: String) {
    guard !state.closed, !state.setupBusy, let parent = channel,
      let row = state.objects.first(where: { $0.key == key }), row.phase != "创建中"
    else { return }
    switch row.capability {
    case "ASR":
      if recognitionKey == key { cancelRecognition() }
      parent.destroyAsr(code: row.source)
      asrObjects.removeValue(forKey: key)
    case "MT":
      if translationKey == key { translation?.cancel() }
      parent.destroyMt(sourceCode: row.source, targetCode: row.target)
      mtObjects.removeValue(forKey: key)
    default:
      if synthesisKey == key { stopSpeech() }
      parent.destroyTts(code: row.source)
      ttsObjects.removeValue(forKey: key)
    }
    phase(key, "已停用")
  }
  func swapLanguages() {
    guard !state.closed, !state.setupBusy else { return }
    guard let parent = channel else {
      showError("请先创建 Channel")
      return
    }
    generation.invalidate()
    let token = generation.current
    cancelRecognition()
    translation?.cancel()
    stopSpeech()
    let previous = state
    state.updating = true
    state.status = "正在中断任务并交换语向…"
    languageUpdate = updateLanguages(parent, previous.targetLanguage, previous.sourceLanguage) { [weak self] result in
      guard let self, self.generation.accepts(token), self.channel === parent else { return }
      self.state.updating = false
      self.state.objects = self.state.objects.map { $0.afterLanguageUpdate() }
      switch result {
      case .success:
        // SDK 已完成语言切换；先归还对象显示状态，再解绑旧请求，晚到终态不能污染新语向。
        self.restorePhase(self.recognitionKey)
        self.restorePhase(self.translationKey)
        self.restorePhase(self.synthesisKey)
        self.recognition = nil
        self.recognitionObject = nil
        self.recognitionKey = nil
        self.translation = nil
        self.translationKey = nil
        self.synthesis = nil
        self.synthesisObject = nil
        self.synthesisKey = nil
        self.playbackRequestId = nil
        self.playbackFormat = nil
        self.state.preparingRecognition = false
        self.state.recording = false
        self.state.hasRecognition = false
        self.state.translation = AtomicDemoRequestState()
        self.state.synthesis = AtomicDemoRequestState()
        self.state.synthesisProgress = nil
        self.state.synthesisTerminal = nil
        self.state.synthesisIsSource = false
        self.state.sourceLanguage = previous.targetLanguage
        self.state.targetLanguage = previous.sourceLanguage
        self.setSourceDisplay(previous.translatedText)
        self.setTranslatedDisplay(previous.sourceText)
        self.state.status = "语向已更新；新对象请手动准备和创建"
      case .failure(let error): self.showError(error.localizedDescription)
      }
    }
  }
  func toggleRecognition() {
    if state.preparingRecognition {
      cancelRecognition()
    } else if state.recording {
      stopRecognition()
    } else if !state.hasRecognition {
      startRecognition()
    }
  }
  func startRecognition() {
    guard state.supports("ASR") else {
      showError(AtomicDemoPolicy.unavailableMessage)
      return
    }
    guard !state.closed, !state.setupBusy, !state.preparingRecognition, recognition == nil else {
      return
    }
    let key = "ASR:\(state.sourceLanguage)"
    guard let target = asrObjects[key] else {
      showError("请先创建该语言 ASR 对象")
      return
    }
    wantsRecording = true
    state.preparingRecognition = true
    recognitionObject = target
    recognitionKey = key
    recordingGeneration.invalidate()
    let token = recordingGeneration.current
    recorder.requestRecordPermission { [weak self, weak target] granted in
      guard let self, self.recordingGeneration.accepts(token), self.wantsRecording, let target,
        self.recognitionObject === target
      else { return }
      guard granted else {
        self.wantsRecording = false
        self.state.preparingRecognition = false
        self.recognitionObject = nil
        self.showError("请允许麦克风权限")
        return
      }
      self.setSourceDisplay("")
      self.state.hasRecognition = true
      self.phase(key, "使用中")
      let callback = AtomicDemoRecognitionCallback(
        ready: { [weak self, weak target] requestId in
          guard let target else { return }
          self?.onRecognitionReady(target: target, requestId: requestId, token: token)
        },
        failure: { [weak self] requestId, _, message in
          guard let self, self.recordingGeneration.accepts(token) else { return }
          self.showError(message)
        })
      self.recognition = target.startRecognition(callback: callback)
    }
  }
  private func onRecognitionReady(target: TmkAtomicAsr, requestId: String, token: UInt64) {
    guard !state.closed, wantsRecording, !state.updating, recordingGeneration.accepts(token),
      recognitionObject === target
    else {
      target.cancelRecognition(requestId: requestId, completion: nil)
      return
    }
    // Ready carries the request identity; it does not depend on the returned handle being assigned.
    do {
      try environment.configureRecording()
      recorder.onInputPCM = { [weak self, weak target] data, _ in
        guard let target else { return }
        let accepted = Self.pushAudioFrameData(target: target, requestId: requestId, pcm: data)
        if !accepted {
          DispatchQueue.main.async { [weak self] in
            // 停录会使已取出的 PCM 迟到并被 SDK 拒绝；不能因此取消仍在等待尾句的请求。
            guard let self, self.recordingGeneration.accepts(token), self.wantsRecording,
              self.recognition?.requestId == requestId
            else { return }
            self.cancelRecognition()
            self.showError("音频输入未被受理")
          }
        }
      }
      try recorder.start()
      state.preparingRecognition = false
      state.recording = true
      state.status = "正在识别"
    } catch {
      target.cancelRecognition(requestId: requestId, completion: nil)
      cancelRecognition()
      showError(error.localizedDescription)
    }
  }
  nonisolated private static func pushAudioFrameData(
    target: TmkAtomicAsr, requestId: String, pcm: Data
  ) -> Bool { target.pushStreamAudioData(requestId: requestId, pcm: pcm) }
  func stopRecognition() {
    recordingGeneration.invalidate()
    wantsRecording = false
    recorder.stop()
    recorder.onInputPCM = nil
    guard let id = recognition?.requestId else { return }
    recognitionObject?.stopRecognition(requestId: id, completion: nil)
    state.recording = false
    state.preparingRecognition = false
    state.status = "正在获取最终识别结果…"
  }
  func cancelRecognition() {
    recordingGeneration.invalidate()
    wantsRecording = false
    recorder.stop()
    recorder.onInputPCM = nil
    if let id = recognition?.requestId {
      recognitionObject?.cancelRecognition(requestId: id, completion: nil)
    } else {
      recognitionObject = nil
      recognitionKey = nil
    }
    state.recording = false
    state.preparingRecognition = false
    state.status = "正在取消识别…"
  }
  func translate() {
    guard state.supports("MT") else {
      showError(AtomicDemoPolicy.unavailableMessage)
      return
    }
    guard !state.closed, !state.setupBusy, translation == nil else { return }
    let key = "MT:\(state.sourceLanguage):\(state.targetLanguage)"
    guard let target = mtObjects[key] else {
      showError("请先创建该语向 MT 对象")
      return
    }
    guard !state.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      showError("请输入原文")
      return
    }
    translationKey = key
    translation = target.translateText(text: state.sourceText)
    if let id = translation?.requestId { state.translation.submit(id) }
    phase(key, "使用中")
  }
  func speak(source: Bool) {
    guard state.supports("TTS") else {
      showError(AtomicDemoPolicy.unavailableMessage)
      return
    }
    guard !state.closed, !state.setupBusy, synthesis == nil else { return }
    let key = "TTS:\(source ? state.sourceLanguage : state.targetLanguage)"
    guard let target = ttsObjects[key] else {
      showError("请先创建该语言 TTS 对象")
      return
    }
    let text = source ? state.sourceText : state.translatedText
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      showError("没有可朗读文本")
      return
    }
    player.stop()
    playbackRequestId = nil
    playbackFormat = nil
    state.synthesisProgress = nil
    state.synthesisTerminal = nil
    synthesisObject = target
    synthesisKey = key
    synthesis = target.startSynthesize(text: text, speed: 1, stream: state.stream)
    if let id = synthesis?.requestId { state.synthesis.submit(id) }
    state.synthesisIsSource = source
    phase(key, "使用中")
  }
  func stopSpeech() {
    if let id = synthesis?.requestId {
      synthesisObject?.stopSynthesize(requestId: id, completion: nil)
    }
    player.stop()
    playbackRequestId = nil
    playbackFormat = nil
    state.synthesis.stop()
  }
  func onRecognized(from engine: AbstractChannelEngine, result: TmkResult<String>, isFinal: Bool) {
    guard !state.closed, !state.updating, let id = result.extraData["request_id"] as? String,
      id == recognition?.requestId
    else { return }
    setSourceDisplay(result.data)
  }
  func onTranslate(from engine: AbstractChannelEngine, result: TmkResult<String>, isFinal: Bool) {
    let id = result.extraData["request_id"] as? String
    guard !state.closed, !state.updating, state.translation.acceptsResult(id) else { return }
    setTranslatedDisplay(result.data)
    state.translation.delivered(id)
  }
  func onAudioDataReceive(
    from engine: AbstractChannelEngine, result: TmkResult<String>, data: Data, channelCount: Int
  ) {
    guard !state.closed, !state.updating, let id = result.extraData["request_id"] as? String,
      state.synthesis.acceptsAudio(id)
    else { return }
    if !data.isEmpty {
      let pcm = AtomicDemoPolicy.pcmFormat(
        encoding: result.extraData["pcm_encoding"] as? String,
        sampleRate: (result.extraData["sample_rate"] as? NSNumber)?.intValue,
        channels: channelCount, byteCount: data.count)
      guard let pcm, (result.extraData["channel_count"] as? NSNumber)?.intValue == channelCount,
        let format = AVAudioFormat(
          commonFormat: .pcmFormatInt16, sampleRate: Double(pcm.sampleRate),
          channels: AVAudioChannelCount(pcm.channels), interleaved: true),
        playbackFormat == nil || playbackFormat?.isEqual(format) == true
      else {
        stopSpeech()
        showError("不支持或发生变化的 PCM 格式")
        return
      }
      if playbackRequestId != id {
        do { try environment.configurePlayback() } catch {
          stopSpeech()
          showError(error.localizedDescription)
          return
        }
        player.setFormat(format)
        player.start()
        playbackRequestId = id
        playbackFormat = format
      }
      player.appendPCM(data, format: playbackFormat ?? format)
    }
    state.receiveSynthesisProgress((result.extraData["tts_progress"] as? NSNumber)?.floatValue)
    state.synthesis.audio(id, isLast: result.isLast)
    if result.isLast {
      player.finish()
      state.status = "音频输入结束，播放器继续排空"
    } else {
      state.status = "正在播放"
    }
  }
  func onEvent(name: String, args: Any?) {
    guard !state.closed, name == "offline_atomic_request", let value = args as? [String: Any],
      value["phase"] as? String == "terminal", let id = value["request_id"] as? String
    else { return }
    var matched = false
    var mtInputTooLong = false
    if id == recognition?.requestId {
      matched = true
      recorder.stop()
      recorder.onInputPCM = nil
      wantsRecording = false
      recognition = nil
      recognitionObject = nil
      restorePhase(recognitionKey)
      recognitionKey = nil
      state.recording = false
      state.preparingRecognition = false
      state.hasRecognition = false
    }
    if id == translation?.requestId {
      matched = true
      translation = nil
      restorePhase(translationKey)
      translationKey = nil
      state.translation.terminal(id)
      mtInputTooLong = value["status"] as? String == "failed"
        && (value["code"] as? Int) == TmkSDKErrorCode.mtInputTooLong.rawValue
      state.mtInputRejected = mtInputTooLong
      if mtInputTooLong { state.status = state.mtInputHint ?? "" }
    }
    if id == synthesis?.requestId {
      matched = true
      if value["status"] as? String != "succeeded" {
        player.stop()
        playbackRequestId = nil
      }
      synthesis = nil
      synthesisObject = nil
      restorePhase(synthesisKey)
      synthesisKey = nil
      state.synthesisTerminal = value["status"] as? String
      state.synthesis.terminal(id)
    }
    if matched, !mtInputTooLong, ["failed", "timed_out"].contains(value["status"] as? String ?? "") {
      showError(value["message"] as? String ?? "请求失败")
    }
  }
  private func restorePhase(_ key: String?) {
    state.objects = state.objects.map { row in row.key == key ? row.afterTerminal() : row }
  }

  func onError(code: Int, message: String) {
    // The correlated terminal event owns the MT input guidance.
    if code != TmkSDKErrorCode.mtInputTooLong.rawValue { showError(message) }
  }
  func close() {
    guard !state.closed else { return }
    state.closed = true
    generation.close()
    preparationGeneration.close()
    modelRefreshGeneration.close()
    recordingGeneration.close()
    if downloadStarted { modelServices.cancelDownload() }
    downloadStarted = false
    if state.downloading { modelProgress.finish(.cancelled) }
    state.modelProgress = modelProgress.progress()
    state.downloading = false
    wantsRecording = false
    creation?.cancel()
    roomCreation?.cancel()
    languageUpdate?.cancel()
    recorder.stop()
    recorder.onInputPCM = nil
    player.stop()
    player.onError = nil
    environment.closeAudio()
    channel?.release()
    asrObjects.removeAll()
    mtObjects.removeAll()
    ttsObjects.removeAll()
    recognition = nil
    translation = nil
    synthesis = nil
    recognitionObject = nil
    synthesisObject = nil
    channel = nil
    room = nil
    downloadListener = nil
  }
}

/// Internal SDK boundary for deterministic lifecycle and package-snapshot tests.
struct AtomicDemoModelServices {
  var verify: (TmkOfflineCapabilityScope, @escaping (Result<Void, Error>) -> Void) -> Void
  var packages: (TmkOfflineCapabilityScope, String) throws -> [TmkOfflineModelPackageInfo]
  var download: (TmkOfflineCapabilityScope, String, TmkOfflineModelDownloadListener) -> Void
  var cancelDownload: () -> Void
  var createChannel: (TmkTranslationChannelConfig, TmkTranslationListener,
    @escaping (Result<TmkTranslationChannel, TmkTranslationError>) -> Void) -> TmkSDKCancellable? = {
      TmkTranslationSDK.shared.createTranslationChannel($0, listener: $1, callback: $2)
    }
  var createRoom: (TmkTranslationRoomConfig,
    @escaping (Result<TmkTranslationRoom, TmkTranslationError>) -> Void) -> TmkSDKCancellable? = {
      TmkTranslationSDK.shared.createTmkTranslationRoom(config: $0, $1)
    }
  static var live: Self {
    Self(verify: { scope, completion in
      TmkTranslationSDK.shared.verifyAuth(.offline, scope: scope) { result in
        completion(result.map { _ in () }.mapError { $0 as Error })
      }
    }, packages: { scope, root in
      try TmkTranslationSDK.shared.getOfflineModelPackageInfos(scope: scope, modelRootDirectory: root)
    }, download: { scope, root, listener in
      TmkTranslationSDK.shared.downloadOfflineModels(scope: scope, modelRootDirectory: root, listener: listener)
    }, cancelDownload: { TmkTranslationSDK.shared.cancelOfflineModelDownload() })
  }
}

private final class AtomicDemoDownloadListener: TmkOfflineModelDownloadListener {
  // SDK releases listeners from GCD main callbacks without a Swift Task. Match the existing
  // callback teardown workaround for this toolchain's isolated-deinit back-deployment crash.
  nonisolated deinit {}
  let packages: ([TmkOfflineModelPackageInfo]) -> Void
  let ready: () -> Void
  let cancelled: () -> Void
  let failure: (TmkTranslationError) -> Void
  init(onPackages: @escaping ([TmkOfflineModelPackageInfo]) -> Void, onReady: @escaping () -> Void,
       onCancelled: @escaping () -> Void, onError: @escaping (TmkTranslationError) -> Void) {
    packages = onPackages; ready = onReady; cancelled = onCancelled; failure = onError
  }
  func onOfflineModelPackageInfosChanged(_ packages: [TmkOfflineModelPackageInfo]) { self.packages(packages) }
  func onOfflineModelEvent(name: String, args: Any?) {
    if name == "offline_model_cancelled" { cancelled() }
  }
  func onOfflineModelReady() { ready() }
  func onOfflineModelError(_ error: TmkTranslationError) { failure(error) }
}

/// One start callback owns an immutable recording intent; it never retains the page or ASR.
private final class AtomicDemoRecognitionCallback: TmkRecognitionCallback {
  // SDK releases this callback at terminal delivery; ARC needs no actor-bound cleanup.
  nonisolated deinit {}
  private let ready: (String) -> Void
  private let failure: (String, Int, String) -> Void
  init(ready: @escaping (String) -> Void, failure: @escaping (String, Int, String) -> Void) {
    self.ready = ready
    self.failure = failure
  }
  func onReady(requestId: String) { ready(requestId) }
  func onError(requestId: String, code: Int, message: String) { failure(requestId, code, message) }
}
