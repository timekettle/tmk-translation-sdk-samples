import AVFoundation
import AudioToolbox
import Foundation

/// The shared native audio implementation remains outside the Atomic page's state machine.
protocol AtomicDemoVoiceIO: AnyObject {
  var onInputPCM: TmkVoiceProcessingIO.InputPCMHandler? { get set }
  var onInterruptionEvent: ((TmkVoiceProcessingIO.InterruptionEvent) -> Void)? { get set }
  func requestRecordPermission(_ completion: @escaping (Bool) -> Void)
  func activateAudioSession(
    sampleRate: Double, framesPerBuffer: UInt32, mode: AVAudioSession.Mode, useSpeaker: Bool) throws
  func start() throws
  func stop()
  func enqueuePlaybackPCM(_ data: Data)
  func clearPlaybackBuffer()
}
extension TmkVoiceProcessingIO: AtomicDemoVoiceIO {}

enum AtomicDemoAudioError: LocalizedError {
  case closed, permissionDenied, invalidPCM
  case interruptionRecoveryFailed(Error)
  var errorDescription: String? {
    switch self {
    case .closed: return "音频页面已关闭"
    case .permissionDenied: return "VoiceProcessingIO 需要麦克风权限，请在系统设置中允许"
    case .invalidPCM: return "音频格式无效或不支持转换"
    case .interruptionRecoveryFailed(let error): return "音频中断恢复失败：\(error.localizedDescription)"
    }
  }
}

/// Two independent roles share one VoiceProcessingIO. Stopping playback never stops live capture.
final class AtomicDemoAudioAdapter {
  // Session.close owns audio cleanup; the adapter only releases its role/session references.
  // Avoid the isolated-deinit back-deploy trampoline on the supported older iOS runtime.
  nonisolated deinit {}
  let recorder: AtomicDemoRecorder
  let player: AtomicDemoPlayer
  private let session: AtomicDemoVoiceSession

  init(
    voiceIO: AtomicDemoVoiceIO,
    converter: AtomicDemoPCMConverting = AtomicDemoPCMConverter(),
    schedulePlayback: @escaping (TimeInterval, @escaping () -> Void) -> (() -> Void) = {
      delay, work in
      let item = DispatchWorkItem(block: work)
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
      return { item.cancel() }
    }
  ) {
    let session = AtomicDemoVoiceSession(
      voiceIO: voiceIO, converter: converter, schedulePlayback: schedulePlayback)
    self.session = session
    recorder = AtomicDemoCaptureRole(session: session)
    player = AtomicDemoPlaybackRole(session: session)
  }
  func configureRecording() throws { try session.configureRecording() }
  func configurePlayback() throws { try session.configurePlayback() }
  func close() { session.close() }
}

/// The native capture callback takes a short snapshot; it never enters main or holds a lock during SDK input.
nonisolated private final class AtomicDemoPCMInputGate {
  private let lock = NSLock()
  private var handler: ((Data, AudioStreamBasicDescription) -> Void)?
  private var active = false
  private var closed = false
  var callback: ((Data, AudioStreamBasicDescription) -> Void)? {
    get {
      lock.lock()
      defer { lock.unlock() }
      return handler
    }
    set {
      lock.lock()
      if !closed { handler = newValue }
      lock.unlock()
    }
  }
  func setActive(_ value: Bool) {
    lock.lock()
    active = value && !closed
    lock.unlock()
  }
  func accept(_ data: Data, format: AudioStreamBasicDescription) {
    lock.lock()
    let callback = active && !closed ? handler : nil
    lock.unlock()
    callback?(data, format)
  }
  func close() {
    lock.lock()
    closed = true
    active = false
    handler = nil
    lock.unlock()
  }
}

private final class AtomicDemoCaptureRole: AtomicDemoRecorder {
  // This role only releases its session reference; session.close performs the audio cleanup.
  nonisolated deinit {}
  let session: AtomicDemoVoiceSession
  init(session: AtomicDemoVoiceSession) { self.session = session }
  var onInputPCM: ((Data, AudioStreamBasicDescription) -> Void)? {
    get { session.inputGate.callback }
    set { session.inputGate.callback = newValue }
  }
  func requestRecordPermission(_ completion: @escaping (Bool) -> Void) {
    session.requestCapturePermission(completion)
  }
  func start() throws { try session.startCapture() }
  func stop() { session.stopCapture() }
}

private final class AtomicDemoPlaybackRole: AtomicDemoPlayer {
  // This role only releases its session reference; session.close performs the audio cleanup.
  nonisolated deinit {}
  let session: AtomicDemoVoiceSession
  init(session: AtomicDemoVoiceSession) { self.session = session }
  var onError: ((Error) -> Void)? {
    get { session.onError }
    set { session.onError = newValue }
  }
  func setFormat(_ format: AVAudioFormat) { session.setPlaybackFormat(format) }
  func start() { session.startPlayback() }
  func appendPCM(_ data: Data, format: AVAudioFormat) {
    session.appendPlayback(data, format: format)
  }
  func finish() { session.finishPlayback() }
  func stop() { session.stopPlayback() }
}

/// Main-thread control owns permission, format and playback scheduling; the input gate alone crosses threads.
private final class AtomicDemoVoiceSession {
  let inputGate = AtomicDemoPCMInputGate()
  var onError: ((Error) -> Void)?
  private let voiceIO: AtomicDemoVoiceIO
  private let converter: AtomicDemoPCMConverting
  private let schedulePlayback: (TimeInterval, @escaping () -> Void) -> (() -> Void)
  private var closed = false
  private var permissionGranted = false
  private var captureGeneration: UInt64 = 0
  private var playbackGeneration: UInt64 = 0
  private var deviceGeneration: UInt64 = 0
  private var capturing = false
  private var playbackWanted = false
  private var hardwareRunning = false
  private var sessionConfigured = false
  private var interrupted = false
  private var playbackFormat: AVAudioFormat?
  private var playbackFinished = false
  private var playbackPrimed = false
  private let pendingPCM = AtomicDemoPCMSpool()
  private var cancelFeed: (() -> Void)?

  init(
    voiceIO: AtomicDemoVoiceIO, converter: AtomicDemoPCMConverting,
    schedulePlayback: @escaping (TimeInterval, @escaping () -> Void) -> (() -> Void)
  ) {
    self.voiceIO = voiceIO
    self.converter = converter
    self.schedulePlayback = schedulePlayback
    let gate = inputGate
    voiceIO.onInputPCM = { data, format, _ in gate.accept(data, format: format) }
  }
  deinit {
    inputGate.close()
    if hardwareRunning { voiceIO.stop() }
  }

  func requestCapturePermission(_ completion: @escaping (Bool) -> Void) {
    guard !closed else { return }
    captureGeneration &+= 1
    let token = captureGeneration
    voiceIO.requestRecordPermission { [weak self] granted in
      guard let self, !self.closed, self.captureGeneration == token else { return }
      self.permissionGranted = granted
      completion(granted)
    }
  }
  func configureRecording() throws {
    guard !closed else { throw AtomicDemoAudioError.closed }
    guard permissionGranted else { throw AtomicDemoAudioError.permissionDenied }
    try configureSessionIfNeeded()
  }
  func configurePlayback() throws {
    guard !closed else { throw AtomicDemoAudioError.closed }
    // VoiceProcessingIO enables input even for TTS-only. Permission must precede session activation.
    if permissionGranted { try configureSessionIfNeeded() }
  }
  private func configureSessionIfNeeded() throws {
    guard !hardwareRunning, !sessionConfigured else { return }
    try voiceIO.activateAudioSession(
      sampleRate: 16000, framesPerBuffer: 1024, mode: .voiceChat, useSpeaker: true)
    sessionConfigured = true
  }
  private func startDeviceIfNeeded() throws {
    guard !hardwareRunning else { return }
    try configureSessionIfNeeded()
    deviceGeneration &+= 1
    let token = deviceGeneration
    voiceIO.onInterruptionEvent = { [weak self] event in
      guard let self, !self.closed, self.deviceGeneration == token, self.hardwareRunning else {
        return
      }
      self.handleInterruption(event)
    }
    do {
      try voiceIO.start()
      hardwareRunning = true
    } catch {
      voiceIO.stop()
      sessionConfigured = false
      deviceGeneration &+= 1
      throw error
    }
  }
  func startCapture() throws {
    guard !closed else { throw AtomicDemoAudioError.closed }
    guard permissionGranted else { throw AtomicDemoAudioError.permissionDenied }
    guard !capturing else { return }
    try startDeviceIfNeeded()
    capturing = true
    inputGate.setActive(!interrupted)
  }
  func stopCapture() {
    captureGeneration &+= 1
    capturing = false
    inputGate.setActive(false)
    stopDeviceIfIdle()
  }
  func setPlaybackFormat(_ format: AVAudioFormat) {
    guard !closed else { return }
    stopPlayback()
    playbackFormat = format
  }
  func startPlayback() {
    guard !closed, playbackFormat != nil, !playbackWanted else { return }
    playbackWanted = true
    playbackFinished = false
    playbackGeneration &+= 1
    let token = playbackGeneration
    if permissionGranted {
      beginPlayback(token: token)
      return
    }
    voiceIO.requestRecordPermission { [weak self] granted in
      guard let self, !self.closed, self.playbackWanted, self.playbackGeneration == token else {
        return
      }
      self.permissionGranted = granted
      if granted {
        self.beginPlayback(token: token)
      } else {
        self.failPlayback(AtomicDemoAudioError.permissionDenied)
      }
    }
  }
  private func beginPlayback(token: UInt64) {
    guard !closed, playbackWanted, playbackGeneration == token else { return }
    do {
      try startDeviceIfNeeded()
      feedNext()
    } catch { failPlayback(error) }
  }
  func appendPlayback(_ data: Data, format: AVAudioFormat) {
    guard !closed, playbackWanted, !playbackFinished else { return }
    guard playbackFormat?.isEqual(format) == true else {
      failPlayback(AtomicDemoAudioError.invalidPCM)
      return
    }
    do {
      let pcm = try converter.convert(data, format: format)
      if !pcm.isEmpty { try pendingPCM.append(pcm) }
      feedNext()
    } catch { failPlayback(error) }
  }
  func finishPlayback() {
    guard !closed, playbackWanted, !playbackFinished else { return }
    do {
      let tail = try converter.finish()
      if !tail.isEmpty { try pendingPCM.append(tail) }
      playbackFinished = true
      feedNext()
    } catch { failPlayback(error) }
  }
  private func feedNext() {
    do { try feedPendingPCM() } catch { failPlayback(error) }
  }
  private func feedPendingPCM() throws {
    guard !closed, playbackWanted, hardwareRunning, !interrupted, cancelFeed == nil else { return }
    // An empty feed queue is not a native playback drain barrier. Keep the device
    // available until explicit stop/close so the final queued PCM cannot be cut off.
    guard pendingPCM.pendingBytes > 0 else { return }
    let scheduledBytes: Int
    if !playbackPrimed {
      // Prime up to one second in small writes before pacing future slices. The
      // native output callback and main-queue timer need not have the same phase.
      var primedBytes = 0
      while pendingPCM.pendingBytes > 0, primedBytes < 32000 {
        let slice = try takePlaybackSlice(maxBytes: min(2048, 32000 - primedBytes))
        voiceIO.enqueuePlaybackPCM(slice)
        primedBytes += slice.count
      }
      guard primedBytes > 0 else { return }
      playbackPrimed = true
      scheduledBytes = min(2048, primedBytes)
    } else {
      let slice = try takePlaybackSlice(maxBytes: 2048)
      voiceIO.enqueuePlaybackPCM(slice)
      scheduledBytes = slice.count
    }
    let token = playbackGeneration
    cancelFeed = schedulePlayback(Double(scheduledBytes) / 2 / 16000) { [weak self] in
      guard let self, !self.closed, self.playbackGeneration == token else { return }
      self.cancelFeed = nil
      self.feedNext()
    }
  }
  private func takePlaybackSlice(maxBytes: Int) throws -> Data {
    try pendingPCM.read(maxBytes: maxBytes)
  }
  func stopPlayback() {
    playbackGeneration &+= 1
    playbackWanted = false
    playbackFinished = false
    playbackPrimed = false
    cancelFeed?()
    cancelFeed = nil
    pendingPCM.reset()
    playbackFormat = nil
    converter.reset()
    voiceIO.clearPlaybackBuffer()
    stopDeviceIfIdle()
  }
  private func failPlayback(_ error: Error) {
    stopPlayback()
    onError?(error)
  }
  private func stopDeviceIfIdle() {
    guard !capturing, !playbackWanted else { return }
    if hardwareRunning { voiceIO.stop() }
    hardwareRunning = false
    sessionConfigured = false
    interrupted = false
    deviceGeneration &+= 1
  }
  private func handleInterruption(_ event: TmkVoiceProcessingIO.InterruptionEvent) {
    switch event {
    case .interrupted:
      interrupted = true
      inputGate.setActive(false)
      cancelFeed?()
      cancelFeed = nil
    case .resumed:
      interrupted = false
      inputGate.setActive(capturing)
      feedNext()
    case .resumeFailed(let error):
      capturing = false
      inputGate.setActive(false)
      stopPlayback()
      onError?(AtomicDemoAudioError.interruptionRecoveryFailed(error))
    }
  }
  func close() {
    guard !closed else { return }
    closed = true
    captureGeneration &+= 1
    capturing = false
    inputGate.close()
    stopPlayback()
    voiceIO.onInterruptionEvent = nil
  }
}

/// PCM awaiting playback lives on disk; reads allocate only one bounded hardware-feed slice.
/// The caller owns serial access. SDK delivery slices cap each write; failure is explicit, never a drop.
final class AtomicDemoPCMSpool {
  private let maxBytes: Int
  private(set) var fileURL: URL?
  private var handle: FileHandle?
  private var readOffset: UInt64 = 0
  private var writeOffset: UInt64 = 0
  private(set) var pendingBytes = 0

  init(maxBytes: Int = 256 * 1024 * 1024) { self.maxBytes = maxBytes }

  func append(_ data: Data) throws {
    guard !data.isEmpty else { return }
    guard data.count <= maxBytes - pendingBytes else {
      throw NSError(domain: "AtomicDemoPCMSpool", code: 1,
        userInfo: [NSLocalizedDescriptionKey: "待播音频超过临时存储容量，请缩短文本后重试"])
    }
    if handle == nil {
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("atomic-pcm-\(UUID().uuidString).tmp")
      guard FileManager.default.createFile(atPath: url.path, contents: nil,
        attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
        throw CocoaError(.fileWriteUnknown)
      }
      fileURL = url
      do { handle = try FileHandle(forUpdating: url) }
      catch { reset(); throw error }
    }
    guard let handle else { throw CocoaError(.fileWriteUnknown) }
    if pendingBytes == 0 {
      try handle.truncate(atOffset: 0)
      readOffset = 0; writeOffset = 0
    }
    // A circular file also bounds disk usage during a long producer/consumer overlap.
    let firstCount = min(data.count, maxBytes - Int(writeOffset))
    try handle.seek(toOffset: writeOffset)
    try handle.write(contentsOf: data.prefix(firstCount))
    if firstCount < data.count {
      try handle.seek(toOffset: 0)
      try handle.write(contentsOf: data.suffix(data.count - firstCount))
    }
    writeOffset = (writeOffset + UInt64(data.count)) % UInt64(maxBytes)
    pendingBytes += data.count
  }

  func read(maxBytes: Int) throws -> Data {
    guard pendingBytes > 0, maxBytes > 0, let handle else { return Data() }
    let count = min(maxBytes, pendingBytes)
    let firstCount = min(count, self.maxBytes - Int(readOffset))
    try handle.seek(toOffset: readOffset)
    var data = try handle.read(upToCount: firstCount) ?? Data()
    guard data.count == firstCount else { throw CocoaError(.fileReadCorruptFile) }
    if firstCount < count {
      try handle.seek(toOffset: 0)
      let tail = try handle.read(upToCount: count - firstCount) ?? Data()
      guard tail.count == count - firstCount else { throw CocoaError(.fileReadCorruptFile) }
      data.append(tail)
    }
    readOffset = (readOffset + UInt64(data.count)) % UInt64(self.maxBytes)
    pendingBytes -= data.count
    return data
  }

  func reset() {
    try? handle?.close()
    handle = nil
    if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    fileURL = nil
    readOffset = 0; writeOffset = 0; pendingBytes = 0
  }
  deinit {
    try? handle?.close()
    if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
  }
}
