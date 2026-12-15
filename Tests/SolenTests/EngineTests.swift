import XCTest
@testable import Solen

/// Runs the offline engine check: analysis, decks, key lock, sync, synth, effects and input.
final class EngineTests: XCTestCase {
    func testAudioCore() {
        XCTAssertEqual(SelfTest.run(), 0, "engine self-test reported failures; see the output above")
    }
}
