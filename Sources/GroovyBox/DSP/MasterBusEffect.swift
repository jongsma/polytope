import Foundation
import GroovyDSP

protocol MasterBusEffect: AnyObject {
    var name: String { get }
    var bypass: Bool { get set }
    var defaultParams: [String: Double] { get }

    /// Param-dict key controlling this effect's bypass, or nil when the
    /// effect must never be bypassed (the safety limiter).
    var bypassParamKey: String? { get }

    /// Bypass state a freshly built chain uses before any UI push.
    /// Analog colour stages default bypassed (matches MasterAnalogUIState);
    /// dynamics default active.
    var defaultBypassed: Bool { get }

    /// The C++ master stage that ports this effect (`GDSP_MASTER_*`, FX to
    /// C++ item 4, ruling 6); 0 (`GDSP_MASTER_NONE`, a passthrough stage)
    /// for an effect without a C++ port, such as a test double.
    var stageType: Int32 { get }

    /// The rate the effect was built for, or nil when it takes the rate only
    /// at `process` (Compressor, Limiter, test doubles). `MasterBusChain`
    /// asserts (DEBUG) that it equals the chain's rate.
    var creationSampleRate: Int? { get }

    /// UI-thread: unpack dict into typed stored fields.
    func updateParams(_ params: [String: Double])

    /// Zero ALL signal-path state (envelopes, filter delay lines, DC blockers,
    /// flux / sag / oversampling buffers, modulation delay lines).  Called by
    /// SequencerEngine when a stage transitions from bypassed to active so the
    /// re-enabled stage starts clean -- no tail from a previous loud passage
    /// bleeding through while frozen state self-heals (TODO 65).
    ///
    /// Config/param fields (drive, threshold, ceiling, ...) are settings, not
    /// state, and MUST NOT be touched.  Cosmetic meters may stay.  Smoothers
    /// whose "clean" value is the current target (not zero) snap to target.
    func reset()

    /// Audio-thread: read typed fields directly.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)
}

extension MasterBusEffect {
    var stageType: Int32 { Int32(GDSP_MASTER_NONE) }
    var creationSampleRate: Int? { nil }
}
