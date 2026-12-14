import AVFoundation
import AudioToolbox
import Foundation

protocol AtomicDemoRecorder: AnyObject {
  var onInputPCM: ((Data, AudioStreamBasicDescription) -> Void)? { get set }
  func requestRecordPermission(_ completion: @escaping (Bool) -> Void)
  func start() throws
  func stop()
}
protocol AtomicDemoPlayer: AnyObject {
  var onError: ((Error) -> Void)? { get set }
  func setFormat(_ format: AVAudioFormat)
  func start()
  func appendPCM(_ data: Data, format: AVAudioFormat)
  func finish()
  func stop()
}
struct AtomicDemoEnvironment {
  let recorder: AtomicDemoRecorder
  let player: AtomicDemoPlayer
  let configureRecording: () throws -> Void
  let configurePlayback: () throws -> Void
  let closeAudio: () -> Void
  static func live() -> AtomicDemoEnvironment {
    let audio = AtomicDemoAudioAdapter(
      voiceIO: TmkVoiceProcessingIO(
        config: TmkVPConfig(
          sampleRate: 16000, channels: 1, bitsPerChannel: 16, framesPerBuffer: 1024)))
    return AtomicDemoEnvironment(
      recorder: audio.recorder, player: audio.player, configureRecording: audio.configureRecording,
      configurePlayback: audio.configurePlayback, closeAudio: audio.close)
  }
}
