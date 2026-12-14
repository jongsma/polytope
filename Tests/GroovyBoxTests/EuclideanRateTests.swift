import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

/// Post-migration clean-up B, quirk 1: the Euclidean delay builds its tap
/// grid at the unit's sample rate (it used a literal 44100, so at 48 kHz
/// every tap came 8.1 % early). The grid is built in three places besides
/// process (create, update, reset); each has its own check here, so a
/// literal 44100 coming back in any one of them goes red.
@Suite("Euclidean delay grid follows the sample rate")
struct EuclideanRateTests {
    static let block = 512

    /// A unit impulse at frame 0, then silence, for 1.1 s in 512-frame
    /// blocks. Returns the frames (counted from the impulse) where the left
    /// output is above `threshold`, and the peak after the impulse frame.
    static func impulseOnsets(_ delay: CppDelay, rate: Int, threshold: Float) -> (onsets: [Int], peak: Float) {
        var left = [Float](repeating: 0, count: block)
        var right = [Float](repeating: 0, count: block)
        let total = Int(1.1 * Double(rate))
        var onsets: [Int] = []
        var rendered = 0
        var peak: Float = 0
        while rendered < total {
            for i in 0..<block { left[i] = 0; right[i] = 0 }
            if rendered == 0 { left[0] = 1; right[0] = 1 }
            delay.process(left: &left, right: &right, frameCount: block, sampleRate: rate)
            for i in 0..<block where rendered + i > 0 {
                peak = max(peak, abs(left[i]))
                if abs(left[i]) > threshold { onsets.append(rendered + i) }
            }
            rendered += block
        }
        return (onsets, peak)
    }

    /// The app's own layout for the defaults (16 steps, 5 taps); step 0
    /// plays one whole cycle later (slot 16).
    static var defaultSlots: [Int] {
        let pattern = EuclideanGenerator(k: 5, n: 16).generate()
        var slots = (1..<16).filter { pattern[$0] }
        if pattern[0] { slots.append(16) }
        return slots
    }

    /// 60 ms (the default TIME) is a whole number of samples at all three
    /// rates, so in milliseconds every onset equals the 44.1 kHz one exactly.
    static func expectedOnsets(rate: Int) -> [Int] {
        let samplesPerStep = Int(60 * Double(rate) / 1000)
        return defaultSlots.map { $0 * samplesPerStep }
    }

    @Test("Euclidean taps sit at the same milliseconds at 44.1, 48 and 96 kHz", arguments: [44100, 48000, 96000])
    func tapsAtTheSameMilliseconds(rate: Int) {
        let delay = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: rate)
        // Defaults (16 steps, 5 taps, DECAY 0.75) except: TIME 60 ms unsynced,
        // no feedback, fully wet, the feedback low-pass wide open. With no
        // feedback the wet is the impulse scaled by each tap's gain (the
        // low-pass and DC blocker sit in the feedback path), 0.18 to 0.58.
        delay.updateParams(["dl_time": 60, "dl_sync": 0, "dl_feedback": 0, "dl_mix": 1, "dl_filter": 20000])

        var left = [Float](repeating: 0, count: Self.block)
        var right = [Float](repeating: 0, count: Self.block)
        // One block of silence adopts the params and settles the MIX ramp.
        delay.process(left: &left, right: &right, frameCount: Self.block, sampleRate: rate)

        let expected = Self.expectedOnsets(rate: rate)
        #expect(Self.defaultSlots.count == 5)

        // The update path (the params above rebuilt the grid).
        let first = Self.impulseOnsets(delay, rate: rate, threshold: 0.05)
        #expect(first.peak > 0.5, "the render is audible")
        #expect(first.onsets == expected, "rate \(rate): onsets \(first.onsets), expected \(expected)")

        // The reset path: reset rebuilds the grid; nothing after it does
        // (the layout is unchanged, so process keeps the reset's taps).
        delay.reset()
        let second = Self.impulseOnsets(delay, rate: rate, threshold: 0.05)
        #expect(second.peak > 0.5, "the render after the reset is audible")
        #expect(second.onsets == expected, "rate \(rate) after reset: onsets \(second.onsets), expected \(expected)")
    }

    @Test("a Euclidean unit at its defaults, never updated, has its taps on the grid of its rate",
          arguments: [44100, 48000, 96000])
    func createdGridFollowsTheRate(rate: Int) {
        // The create path: no params update, so the taps are the ones create
        // built (process rebuilds only on a layout change). Defaults: TIME
        // 60 ms, FEEDBACK 0.4, MIX 0.5, DECAY 0.75, low-pass 6 kHz. The five
        // direct taps come out at 0.092 to 0.29 (gain x 1.78 / gain sum x
        // MIX); the loudest feedback echo is under 0.045 (measured: the 0.4 feedback
        // over the gain sum, through the low-pass), so 0.065 separates them.
        let delay = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: rate)
        let expected = Self.expectedOnsets(rate: rate)
        let result = Self.impulseOnsets(delay, rate: rate, threshold: 0.065)
        #expect(result.peak > 0.25, "the render is audible")
        #expect(result.onsets == expected, "rate \(rate) defaults: onsets \(result.onsets), expected \(expected)")
    }
}
