import XCTest
@testable import SDKDemo

final class AtomicDemoTests: XCTestCase {
    func testObjectSelectionFollowsCapabilityAndLanguageDirection() {
        let rows = AtomicDemoPolicy.objects(mode: "ALL", source: "zh", target: "en")
        XCTAssertEqual(rows.filter(\.selected).map(\.key), ["ASR:zh", "MT:zh:en", "TTS:en"])
        let translation = AtomicDemoPolicy.objects(mode: "MT", source: "zh", target: "en")
        XCTAssertEqual(translation.map(\.key), ["MT:zh:en", "MT:en:zh"])
        let sameLanguage = AtomicDemoPolicy.objects(mode: "TTS", source: "en", target: "en")
        XCTAssertEqual(sameLanguage.map(\.key), ["TTS:en"])
    }

    func testStopIgnoresLateAudioUntilMatchingRequestFinishes() {
        var state = AtomicDemoRequestState()
        state.submit("first")
        state.stop()
        XCTAssertFalse(state.acceptsResult("first"))
        XCTAssertFalse(state.acceptsAudio("first"))
        state.terminal("other")
        XCTAssertTrue(state.busy)
        state.terminal("first")
        state.submit("next")
        XCTAssertFalse(state.acceptsResult("first"))
        XCTAssertTrue(state.acceptsAudio("next"))
        state.audio("next", isLast: true)
        XCTAssertFalse(state.acceptsAudio("next"))
        XCTAssertTrue(state.acceptsResult("next"))
        state.terminal("next")
        XCTAssertFalse(state.busy)
    }

    func testPcmRequiresWholeFramesAndSupportedEncoding() {
        XCTAssertEqual(AtomicDemoPolicy.pcmFormat(encoding: "pcm_s16le", sampleRate: 16000,
                                                  channels: 2, byteCount: 4),
                       AtomicDemoPcmFormat(sampleRate: 16000, channels: 2))
        XCTAssertNil(AtomicDemoPolicy.pcmFormat(encoding: "pcm_s16le", sampleRate: 16000,
                                                channels: 2, byteCount: 2))
        XCTAssertNil(AtomicDemoPolicy.pcmFormat(encoding: "mp3", sampleRate: 16000,
                                                channels: 1, byteCount: 2))
    }
}
