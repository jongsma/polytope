import Foundation
import SwiftUI

/// UI-side smoothed meter state. Polls `MeterState` at 30 Hz and applies
/// exponential decay plus configurable peak-hold. Observed by the mixer
/// column's meters and the control bar's output meter.
@Observable
final class MeterUiState: @unchecked Sendable {
    struct MeterValues: Equatable {
        var currentDb: Float = -60
        var peakHoldDb: Float = -60
        var peakHoldTimeRemaining: Float = 0
    }

    var trackMeters: [MeterValues] = Array(repeating: .init(), count: 6)
    var masterLeft: MeterValues = .init()
    var masterRight: MeterValues = .init()

    private let meterState: MeterState
    private var pollTimer: Timer?
    /// Counts `stop()` calls: a poll that stops the transport (the song
    /// end, S7) skips the meter update after it, so the meters stay reset.
    @ObservationIgnored private var stopCount = 0

    /// Run first on every poll tick (main thread, 30 Hz while playing).
    /// `SequencerEngine` hangs its playhead read here (`pollAudioThread`:
    /// the step indicator and page Follow).
    @ObservationIgnored var onPoll: (() -> Void)?
    private var injectedPeakHoldDuration: Float?  // For testing

    /// Fall rate when current/held peak is releasing, in dB per second.
    private let releaseRateDbPerSec: Float = 30.0

    /// Floor of the meter display. Values below this clamp to -60.
    static let floorDb: Float = -60

    init(meterState: MeterState) {
        self.meterState = meterState
    }

    /// Test-only initializer with injected duration.
    init(meterState: MeterState, peakHoldDurationForTesting: Float) {
        self.meterState = meterState
        self.injectedPeakHoldDuration = peakHoldDurationForTesting
    }

    deinit {
        pollTimer?.invalidate()
    }

    func start() {
        guard pollTimer == nil else { return }
        // Common run-loop modes, so the poll (meters, step indicator)
        // keeps running while a menu or a slider drag tracks (same as
        // DynamicsPanel's meter timer).
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick(dt: 1.0 / 30.0)
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func stop() {
        stopCount &+= 1
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func resetAll() {
        trackMeters = Array(repeating: .init(), count: 6)
        masterLeft = .init()
        masterRight = .init()
    }

    private func tick(dt: Float) {
        let stops = stopCount
        onPoll?()
        // The poll stopped the transport: no update after the reset.
        guard stopCount == stops else { return }
        for t in 0..<6 {
            let linear = meterState.readPeak(index: t)
            update(&trackMeters[t], newLinear: linear, dt: dt)
        }
        let lL = meterState.readPeak(index: MeterState.masterLeftIndex)
        let lR = meterState.readPeak(index: MeterState.masterRightIndex)
        update(&masterLeft, newLinear: lL, dt: dt)
        update(&masterRight, newLinear: lR, dt: dt)
    }

    /// Test-only entry point into the per-frame update logic.
    func tickForTesting(dt: Float) {
        tick(dt: dt)
    }

    private func update(_ values: inout MeterValues, newLinear: Float, dt: Float) {
        let newDb = max(Self.floorDb, Self.linearToDb(newLinear))

        // Current level: instant rise, decay at release rate.
        if newDb > values.currentDb {
            values.currentDb = newDb
        } else {
            values.currentDb = max(Self.floorDb, values.currentDb - releaseRateDbPerSec * dt)
        }

        // Peak-hold: reset on exceed, else countdown, else decay.
        if newDb >= values.peakHoldDb {
            values.peakHoldDb = newDb
            values.peakHoldTimeRemaining = peakHoldDuration
        } else if values.peakHoldTimeRemaining > 0 {
            values.peakHoldTimeRemaining -= dt
        } else {
            values.peakHoldDb = max(Self.floorDb, values.peakHoldDb - releaseRateDbPerSec * dt)
        }
    }

    // MARK: - Preferences

    /// Read via `UserDefaults.standard` rather than `@AppStorage` so tests can
    /// inject values without SwiftUI views. The Preferences window sub-project
    /// will write to this same key via `@AppStorage`.
    var peakHoldDuration: Float {
        if let injected = injectedPeakHoldDuration {
            return injected
        }
        let persisted = UserDefaults.standard.double(forKey: "com.tonefreak.groovybox.preferences.peakHoldSeconds")
        return persisted > 0 ? Float(persisted) : 2.0
    }

    /// Test-only exposure of the computed preference.
    var peakHoldDurationForTesting: Float { peakHoldDuration }

    // MARK: - dB conversion

    /// Convert linear peak amplitude (>= 0) to dB. `0` returns `-infinity`.
    static func linearToDb(_ linear: Float) -> Float {
        guard linear > 0 else { return -.infinity }
        return 20 * log10f(linear)
    }
}
