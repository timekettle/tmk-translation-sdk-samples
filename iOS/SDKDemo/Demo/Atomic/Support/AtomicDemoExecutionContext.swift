import Foundation
import TmkTranslationSDK

/// App-lifetime infrastructure. The SDK borrows it and page teardown never shuts it down.
nonisolated final class AtomicDemoExecutionContext: TmkAtomicExecutionContext {
  static let shared = AtomicDemoExecutionContext()
  private let creation = DispatchQueue(label: "demo.atomic.creation", qos: .userInitiated)
  private let asr = DispatchQueue(label: "demo.atomic.asr", qos: .userInitiated)
  private let mt = DispatchQueue(label: "demo.atomic.mt", qos: .userInitiated)
  private let tts = DispatchQueue(label: "demo.atomic.tts", qos: .userInitiated)
  let preparation = DispatchQueue(label: "demo.atomic.prepare", qos: .userInitiated)
  func execute(owner: AtomicExecutionOwner, work: @escaping () -> Void) throws {
    let queue: DispatchQueue
    switch owner {
    case .nativeCreation: queue = creation
    case .asr: queue = asr
    case .mt: queue = mt
    case .tts: queue = tts
    }
    queue.async(execute: work)
  }
}
