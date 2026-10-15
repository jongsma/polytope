import Foundation

/// Lock-free live LFO phases and bar position for the LFO panel display.
/// Same pattern as `ModulationMonitorState`: storage allocated at init,
/// aligned `Double` stores from the render callback (atomic on ARM64 and
/// x86_64, no allocation), UI reads at display refresh. The UI may see a
/// value up to one block stale (ruling P3).
final class LFOMonitorState: @unchecked Sendable {
    static let lfoCount = 4
    /// Sixteenth steps per bar: `stepSamples` is a sixteenth note (ruling P2).
    static let stepsPerBar = 16

    /// `lfoCount` raw phases, then the bar position.
    private let storage: UnsafeMutablePointer<Double>

    init() {
        storage = UnsafeMutablePointer<Double>.allocate(capacity: Self.lfoCount + 1)
        storage.initialize(repeating: 0, count: Self.lfoCount + 1)
    }

    deinit {
        storage.deinitialize(count: Self.lfoCount + 1)
        storage.deallocate()
    }

    /// Audio thread, once per block: each LFO's raw phase (before
    /// `phaseOffset`) and the bar position. Extra LFOs are ignored.
    func publish(lfos: [LFO], barPosition: Double) {
        let n = min(Self.lfoCount, lfos.count)
        for i in 0..<n { storage[i] = lfos[i].phase }
        storage[Self.lfoCount] = barPosition
    }

    /// UI read; 0 for an invalid index.
    func phase(lfo i: Int) -> Double {
        guard i >= 0, i < Self.lfoCount else { return 0 }
        return storage[i]
    }

    var barPosition: Double { storage[Self.lfoCount] }

    /// Position in the current bar, 0..<1, counting 16 steps from the
    /// transport start (ruling P2). The callback passes the absolute grid
    /// step (`SequencerPosition.stepsElapsed`), so bars stay aligned with
    /// synced LFOs on any pattern length. 0 before the first block
    /// (`step` -1) or with no step length.
    static func barPosition(step: Int, sampleInStep: Int, stepSamples: Int) -> Double {
        guard step >= 0, stepSamples > 0 else { return 0 }
        let within = min(max(Double(sampleInStep) / Double(stepSamples), 0), 1)
        let b = (Double(step % stepsPerBar) + within) / Double(stepsPerBar)
        return b < 1 ? b : 0
    }
}
