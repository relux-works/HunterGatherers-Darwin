import Foundation
import XCTest

final class AppleReceiveToneTests: XCTestCase {
    // At real callback rates, the agreed 440→880→440 sequence passes. Silence, a wrong
    // frequency, a constant tone and brief spikes never acknowledge a three-tone journey.
    func testKnownSequenceAndNegativeControls() {
        for rate: Double in [8_000, 44_100, 48_000] {
            var meter = ToneSequence()
            func feed(_ frequency: Double, seconds: Double = 0.35, gain: Double = 0.18) {
                for i in 0..<Int(rate * seconds) {
                    meter.add(gain * sin(2 * .pi * frequency * Double(i) / rate), rate: rate)
                }
            }
            meter.begin(.silence)
            feed(0, seconds: 0.55)
            XCTAssertGreaterThanOrEqual(meter.silentWindows, 10)
            XCTAssertFalse(meter.noisyControl)
            feed(555)
            XCTAssertTrue(meter.noisyControl)
            meter.begin(.tones)
            feed(0)
            feed(555)
            feed(440, seconds: 0.10)
            feed(0)
            XCTAssertEqual(meter.observedTones, 0)
            feed(440)
            feed(440)
            XCTAssertEqual(meter.observedTones, 1)
            feed(880)
            feed(440)
            XCTAssertEqual(meter.observedTones, 3)
            meter.begin(.idle)
            feed(440)
            XCTAssertEqual(meter.windows, 0)
        }
    }
}
