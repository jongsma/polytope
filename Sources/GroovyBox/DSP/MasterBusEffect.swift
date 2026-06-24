import Foundation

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
