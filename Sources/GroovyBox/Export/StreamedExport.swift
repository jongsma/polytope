import Foundation
import GroovyDSP

/// Offline render of streamed tracks for audio export.
///
/// Every export path renders its tracks here through a private
/// `StreamingVoices`, block by block, with fresh LFOs driving the
/// synth-parameter region of a `ModOffsetTable` exactly as the live
/// callback does. Triggers use the export's own step and groove math; no
/// chokes are applied (ruling 7: export never chokes). Mix modulation
/// (gain / pan / spread LFOs) stays off in export. Off the audio thread
/// only.
enum StreamedExport {

    static let blockSize = 512

    /// One trigger at an absolute sample position in the export.
    private struct Trigger {
        var sample: Int
        var track: Int
        var noteIndex: Int
        var velocity: Float
        var gain: Float
        var pan: Float
        var panRole: Int32
        var stemB: Int32
    }

    /// Whether `track` renders through the streaming voice pool.
    static func isStreamed(_ track: TrackState) -> Bool {
        track.engine.streamKind != Int32(GDSP_ENGINE_NONE)
    }

    /// Render every unmuted streamed track in `trackIndices` to its own
    /// stereo buffer of the export length (`samplesPerStep * steps *
    /// repetitions`). Non-streamed tracks are absent from the result; an
    /// empty result means nothing streamed was selected.
    ///
    /// - Parameters:
    ///   - setups: `StreamingVoices.lastSetups` of the live engine.
    ///   - lfoConfigs: the LFO bank as `GroovyPreset.from` persists it.
    ///     Fresh LFOs start at phase 0; synth slots are resolved against
    ///     `pattern` (`StreamedEngines.synthSlot`).
    static func renderTracks(
        pattern: SequencerPattern,
        setups: [GDSPTrackSetup],
        lfoConfigs: [LFOPersistedConfig],
        trackIndices: [Int],
        steps: Int,
        repetitions: Int,
        sampleRate: Int
    ) -> [Int: (l: [Float], r: [Float])] {
        let maxTracks = Int(GDSP_MAX_TRACKS)
        let streamed = trackIndices.filter { idx in
            idx >= 0 && idx < pattern.tracks.count && idx < maxTracks
                && !pattern.tracks[idx].muted && isStreamed(pattern.tracks[idx])
        }
        guard !streamed.isEmpty else { return [:] }

        let samplesPerStep = Int(round(Double(sampleRate) * 60.0 / pattern.bpm / 4.0))
        let totalSamples = samplesPerStep * steps * repetitions
        var result: [Int: (l: [Float], r: [Float])] = [:]
        for idx in streamed {
            result[idx] = ([Float](repeating: 0, count: totalSamples),
                           [Float](repeating: 0, count: totalSamples))
        }
        guard totalSamples > 0 else { return result }

        let triggers = buildTriggers(pattern: pattern, tracks: streamed, steps: steps,
                                     repetitions: repetitions, samplesPerStep: samplesPerStep,
                                     totalSamples: totalSamples)

        let voices = StreamingVoices(sampleRate: sampleRate)
        for (t, setup) in setups.enumerated() where t < maxTracks {
            voices.publish(track: t, setup: setup)
        }

        let lfos = makeLFOs(lfoConfigs, pattern: pattern)
        let table = ModOffsetTable(trackCount: maxTracks)
        let ramps = [TrackMixRamp](repeating: TrackMixRamp(), count: maxTracks)

        // Hits keep ringing across block boundaries; the last one is cut
        // at the export length.
        var next = 0
        var blockStart = 0
        while blockStart < totalSamples {
            let frames = blockSize
            tickLFOs(lfos, table: table, blockStart: blockStart, frames: frames,
                     samplesPerStep: samplesPerStep, bpm: pattern.bpm,
                     sampleRate: Double(sampleRate))
            voices.beginBlock()
            while next < triggers.count, triggers[next].sample < blockStart + frames {
                let e = triggers[next]
                voices.addTrigger(track: e.track, offset: e.sample - blockStart,
                                  noteIndex: e.noteIndex, velocity: e.velocity, gain: e.gain,
                                  pan: e.pan, panRole: e.panRole, stemB: e.stemB)
                next += 1
            }
            voices.render(frames: frames, synthOffsets: table.synthBase(),
                          offsetStride: table.stride, offsetEngines: table.synthEngines(),
                          ramps: ramps)

            let count = min(frames, totalSamples - blockStart)
            for idx in streamed {
                let srcL = voices.output(track: idx, channel: 0)
                let srcR = voices.output(track: idx, channel: 1)
                result[idx]?.l.withUnsafeMutableBufferPointer { dst in
                    for i in 0..<count { dst[blockStart + i] = srcL[i] }
                }
                result[idx]?.r.withUnsafeMutableBufferPointer { dst in
                    for i in 0..<count { dst[blockStart + i] = srcR[i] }
                }
            }
            blockStart += frames
        }
        return result
    }

    /// The LFO pass for one export block: synced LFOs read the grid
    /// position at the block end (the export starts on step 0 at sample 0),
    /// like the live callback. Free LFOs advance at the export `sampleRate`.
    static func tickLFOs(_ lfos: [LFO], table: ModOffsetTable, blockStart: Int, frames: Int,
                         samplesPerStep: Int, bpm: Double,
                         sampleRate: Double = Double(Const.sampleRate)) {
        let grid = samplesPerStep > 0
            ? Double(blockStart + frames) / Double(samplesPerStep) : nil
        accumulateLFOs(lfos: lfos, table: table, frameCount: frames, bpm: bpm, gridSteps: grid,
                       sampleRate: sampleRate)
    }

    /// Triggers in time order, with the live callback's velocity, gain,
    /// pan and stem rules and the export's step and groove math. Hits at or past the
    /// export end are dropped (they would write nothing).
    private static func buildTriggers(pattern: SequencerPattern, tracks: [Int], steps: Int,
                                      repetitions: Int, samplesPerStep: Int,
                                      totalSamples: Int) -> [Trigger] {
        var out: [Trigger] = []
        for rep in 0..<repetitions {
            let repOffset = rep * steps * samplesPerStep
            for step in 0..<steps {
                let stepOffset = repOffset + step * samplesPerStep
                let grooveIdx = step % pattern.grooveOffsets.count
                let grooveOffset = Int(pattern.grooveOffsets[grooveIdx] * Double(samplesPerStep))
                let start = max(0, stepOffset + grooveOffset)
                guard start < totalSamples else { continue }

                for trackIdx in tracks {
                    let track = pattern.tracks[trackIdx]
                    let stepIdx = step % track.steps.count
                    guard track.steps[stepIdx] else { continue }
                    let noteIndex = track.engine.isTonal
                        ? StreamedEngines.resolveNoteIndex(track.notes[step % track.notes.count])
                        : -1
                    let velocity = track.velocities[stepIdx]
                    func add(pan: Float, role: Int32, stemB: Int32) {
                        out.append(Trigger(sample: start, track: trackIdx, noteIndex: noteIndex,
                                           velocity: velocity, gain: track.gain, pan: pan,
                                           panRole: role, stemB: stemB))
                    }
                    if let stemA = track.stemA, let stemB = track.stemB {
                        if stepIdx < stemA.count && stemA[stepIdx] {
                            add(pan: -track.panSpread, role: -1, stemB: 0)
                        }
                        if stepIdx < stemB.count && stemB[stepIdx] {
                            add(pan: track.panSpread, role: 1, stemB: 1)
                        }
                    } else {
                        add(pan: track.pan, role: 0, stemB: 0)
                    }
                }
            }
        }
        // Groove offsets can reorder neighbouring steps; stable by step.
        return out.enumerated()
            .sorted { ($0.element.sample, $0.offset) < ($1.element.sample, $1.offset) }
            .map(\.element)
    }

    /// Fresh LFOs from persisted configs (phase 0), with every `.synth`
    /// binding's slot resolved against `pattern`; an unresolved slot would
    /// silently drop the modulation.
    private static func makeLFOs(_ configs: [LFOPersistedConfig],
                                 pattern: SequencerPattern) -> [LFO] {
        configs.map { config in
            let lfo = LFO(enabled: config.enabled, rateHz: config.rateHz,
                          shape: config.shape, phase: 0)
            lfo.rateMode = config.rateMode ?? .free
            lfo.division = config.division ?? .quarter
            lfo.phaseOffset = config.phaseOffset ?? 0
            lfo.polarity = config.polarity ?? .bipolar
            var bindings = config.bindings
            for i in bindings.indices where bindings[i].target.kind == .synth {
                StreamedEngines.resolve(&bindings[i].target, in: pattern)
            }
            lfo.bindings = bindings
            return lfo
        }
    }
}
