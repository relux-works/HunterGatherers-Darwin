import Foundation

/// Streaming 50ms Goertzel windows at the two agreed frequencies. Only aggregate energy,
/// consecutive classifications and the order of the detected tones survive a callback.
struct ToneSequence {
    enum Phase { case idle, silence, tones }
    private(set) var phase = Phase.idle
    private(set) var silentWindows = 0
    private(set) var noisyControl = false
    private(set) var observedTones = 0
    private(set) var windows = 0
    private var consecutive = 0
    private var rate: Double = 0
    private var samples = 0
    private var length = 0
    private var energy: Double = 0
    private var low = Band(), high = Band()

    private struct Band {
        var coefficient: Double = 0
        var older: Double = 0, recent: Double = 0

        mutating func add(_ value: Double) {
            let next = value + coefficient * recent - older
            older = recent
            recent = next
        }

        var power: Double { older * older + recent * recent - coefficient * older * recent }
        mutating func clear() { older = 0; recent = 0 }
    }

    mutating func begin(_ target: Phase) {
        self = ToneSequence()
        phase = target
    }

    mutating func add(_ value: Double, rate sampleRate: Double) {
        guard phase != .idle, value.isFinite, (8_000...192_000).contains(sampleRate) else { return }
        if sampleRate != rate {
            rate = sampleRate
            length = Int((sampleRate * 0.050).rounded())
            low.coefficient = 2 * cos(2 * .pi * 440 / rate)
            high.coefficient = 2 * cos(2 * .pi * 880 / rate)
            clearWindow()
            consecutive = 0
        }
        samples += 1
        energy += value * value
        low.add(value)
        high.add(value)
        guard samples == length else { return }
        defer { clearWindow() }
        windows += 1
        let meanSquare = energy / Double(length)
        if phase == .silence {
            if meanSquare <= 0.003 * 0.003 { silentWindows += 1 }
            else { noisyControl = true }
            return
        }
        guard meanSquare >= 0.008 * 0.008, observedTones < 3 else { consecutive = 0; return }
        let norm = Double(length) * energy
        let strong = 2 * (observedTones == 1 ? high.power : low.power) / norm
        let other = 2 * (observedTones == 1 ? low.power : high.power) / norm
        consecutive = strong > 0.68 && other < 0.12 ? consecutive + 1 : 0
        if consecutive == 5 {
            observedTones += 1
            consecutive = 0
        }
    }

    private mutating func clearWindow() {
        energy = 0
        samples = 0
        low.clear()
        high.clear()
    }
}
