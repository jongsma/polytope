import Foundation

protocol DelayEffect: AnyObject {
    var name: String { get }

    func updateParams(_ params: [String: Double])

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)

    func reset()

    /// Audio thread, once per block before `process`. `mod` holds this
    /// track's LFO offsets (normalised knob space). The effect copies the
    /// offsets it reads into its own fields and derives effective values
    /// from its `updateParams` bases. Must not allocate, lock or rebuild
    /// topology. Effects not yet migrated use the no-op default.
    func applyModulation(_ mod: FXModulation)

    /// The longest time from input to an echo at the current params, in
    /// samples at `Const.sampleRate` (BPM sync included, since the synced
    /// time arrives as `dl_time`; LFO offsets not). RING OUT holds at
    /// least this long so it does not end between echoes. UI thread.
    var longestDelaySamples: Int { get }
}

extension DelayEffect {
    func applyModulation(_ mod: FXModulation) {}
    var longestDelaySamples: Int { 0 }
}

class DelayProcessor {
    private(set) var type: Int = 0
    private var effect: DelayEffect?
    /// The ramped input send (track FX bypass). It belongs to the processor,
    /// not the effect, so `updateType` keeps it. See `FXSendGate`.
    let sendGate = FXSendGate()

    /// UI thread: open or close the input send. A closed send lets the
    /// delay tail ring out while the dry signal passes at unity.
    func setSendOpen(_ open: Bool) {
        sendGate.target = open ? 1 : 0
    }

    var sendTarget: Float { sendGate.target }
    var sendGain: Float { sendGate.current }

    /// The active effect's longest delay in samples; 0 with no type or a
    /// closed send. UI thread (export).
    var longestDelaySamples: Int {
        guard type > 0, sendTarget > 0, let effect else { return 0 }
        return effect.longestDelaySamples
    }

    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        // Thread-safety posture (accepted codebase pattern): this method runs on the
        // UI thread; process() runs on the audio thread.  Swift classes do not
        // guarantee atomic reference writes, so there is a narrow window between the
        // reference assignment and the audio thread's next process() call where the
        // old engine could be mid-render or the new reference could be partially
        // visible.
        //
        // Mitigation (no tail handoff required per the plan):
        //   - Build and fully configure the new instance BEFORE the single assignment.
        //   - A single Swift reference assignment is one store instruction on arm64/x86
        //     and is as close to atomic as we can cheaply get without OSAllocatedUnfairLock.
        //   - The worst case is one corrupted block at the switch boundary; the NaN
        //     flush guards in each engine's process() recover within a block.
        //
        // If a stronger guarantee is ever needed, wrap `effect` in
        // OSAllocatedUnfairLock<(any DelayEffect)?> and lock in both updateType and
        // process.  That adds ~6 ns/call overhead -- acceptable but not worth it until
        // audible glitches are measured.
        let newEffect: (any DelayEffect)?
        switch newType {
        case 1: newEffect = EuclideanDelay(sampleRate: sampleRate)
        case 2: newEffect = BBDDelay(sampleRate: sampleRate)
        case 3: newEffect = PerBandDelay(sampleRate: sampleRate)
        case 4: newEffect = PitchShiftDelay(sampleRate: sampleRate)
        case 5: newEffect = WaveguideDelay(sampleRate: sampleRate)
        default: newEffect = nil
        }
        // Single assignment after full construction. Audio thread reads `effect`
        // next block; new instance is completely initialised at this point.
        effect = newEffect
    }

    /// UI thread: set the type and params, and open or close the send
    /// (closed for a bypassed lane). The engine's setter and the export
    /// snapshot both configure a delay through this.
    func configure(type: Int, params: [String: Double], sendOpen: Bool) {
        updateType(type, sampleRate: Const.sampleRate)
        updateParams(params)
        setSendOpen(sendOpen)
    }

    /// UI thread: push a params dict into the active effect.
    func updateParams(_ params: [String: Double]) {
        effect?.updateParams(params)
    }

    /// Audio thread.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        guard type > 0, let effect else {
            sendGate.settle()
            return
        }
        if frameCount > sendGate.capacity && !sendGate.isOpenAndSettled {
            // Export processes a whole file in one call; the callback never
            // exceeds the gate's scratch. See `FXSendGate.processInChunks`.
            sendGate.processInChunks(left: &left, right: &right, frameCount: frameCount) { l, r, n in
                effect.process(left: &l, right: &r, frameCount: n, sampleRate: sampleRate)
            }
            return
        }
        let gated = sendGate.beginBlock(left: &left, right: &right, frameCount: frameCount)
        effect.process(left: &left, right: &right,
                      frameCount: frameCount, sampleRate: sampleRate)
        if gated {
            sendGate.endBlock(left: &left, right: &right, frameCount: frameCount)
        }
    }

    /// Audio thread, before `process`.
    func applyModulation(_ mod: FXModulation) {
        guard type > 0, let effect else { return }
        effect.applyModulation(mod)
    }

    /// Clear all internal DSP state on the inner effect (delay lines,
    /// filter memory, LFO phase). Used before/after offline export.
    func reset() {
        effect?.reset()
        sendGate.settle()
    }
}
