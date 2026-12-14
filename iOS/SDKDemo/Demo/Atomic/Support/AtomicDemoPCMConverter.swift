import AVFoundation
import Foundation

protocol AtomicDemoPCMConverting: AnyObject {
  func convert(_ data: Data, format: AVAudioFormat) throws -> Data
  func finish() throws -> Data
  func reset()
}

/// VoiceProcessingIO consumes mono 16 kHz PCM16; preserve native TTS rate until this boundary.
final class AtomicDemoPCMConverter: AtomicDemoPCMConverting {
  // reset() clears conversion state before session close; releasing AVFoundation values needs no
  // actor hop, avoiding the isolated-deinit back-deploy crash on older iOS runtimes.
  nonisolated deinit {}
  private let outputFormat = AVAudioFormat(
    commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
  private var inputFormat: AVAudioFormat?
  private var converter: AVAudioConverter?
  private var finished = false

  func convert(_ data: Data, format: AVAudioFormat) throws -> Data {
    guard !finished, format.commonFormat == .pcmFormatInt16, format.isInterleaved,
      format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0,
      data.count.isMultiple(of: Int(format.channelCount) * 2)
    else {
      throw AtomicDemoAudioError.invalidPCM
    }
    if data.isEmpty { return Data() }
    if let inputFormat, !inputFormat.isEqual(format) { throw AtomicDemoAudioError.invalidPCM }
    if inputFormat == nil {
      inputFormat = format
      if !format.isEqual(outputFormat) {
        guard let value = AVAudioConverter(from: format, to: outputFormat) else {
          throw AtomicDemoAudioError.invalidPCM
        }
        converter = value
      }
    }
    guard let converter else { return data }
    let frames = data.count / Int(format.channelCount) / 2
    guard frames <= Int(UInt32.max),
      let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
      let destination = input.mutableAudioBufferList.pointee.mBuffers.mData
    else { throw AtomicDemoAudioError.invalidPCM }
    input.frameLength = AVAudioFrameCount(frames)
    data.withUnsafeBytes { bytes in
      if let base = bytes.baseAddress { memcpy(destination, base, data.count) }
    }
    let estimate = ceil(Double(frames) * outputFormat.sampleRate / format.sampleRate) + 512
    guard estimate < Double(UInt32.max) else { throw AtomicDemoAudioError.invalidPCM }
    var supplied = false
    return try drain(converter, capacity: AVAudioFrameCount(max(1024, estimate))) { _, status in
      if supplied {
        status.pointee = .noDataNow
        return nil
      }
      supplied = true
      status.pointee = .haveData
      return input
    }
  }

  func finish() throws -> Data {
    guard !finished else { return Data() }
    finished = true
    guard let converter else { return Data() }
    return try drain(converter, capacity: 1024) { _, status in
      status.pointee = .endOfStream
      return nil
    }
  }

  func reset() {
    converter?.reset()
    converter = nil
    inputFormat = nil
    finished = false
  }

  private func drain(
    _ converter: AVAudioConverter, capacity: AVAudioFrameCount,
    input: @escaping AVAudioConverterInputBlock
  ) throws -> Data {
    var result = Data()
    while true {
      guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
        throw AtomicDemoAudioError.invalidPCM
      }
      var failure: NSError?
      let status = converter.convert(to: output, error: &failure, withInputFrom: input)
      if let failure { throw failure }
      if status == .error { throw AtomicDemoAudioError.invalidPCM }
      if output.frameLength > 0, let base = output.audioBufferList.pointee.mBuffers.mData {
        result.append(Data(bytes: base, count: Int(output.frameLength) * 2))
      }
      if status != .haveData || output.frameLength == 0 { return result }
    }
  }
}
