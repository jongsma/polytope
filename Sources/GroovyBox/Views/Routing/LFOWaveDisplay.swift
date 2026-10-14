import SwiftUI

/// Read-only display of an LFO's output over one bar (4 beats) at the
/// current tempo. Redraws at display refresh from the live phase and bar
/// position (`LFOMonitorState`). While playing, an orange playhead sweeps
/// the bar; while stopped, a synced LFO is drawn from phase 0 (where it restarts)
/// and a free LFO from its current phase.
/// No gestures: all editing is on the controls below (spec decision 3).
struct LFOWaveDisplay: View {
    let lfoIndex: Int
    let lfo: LFO
    let engine: SequencerEngine

    var body: some View {
        // Observed reads outside the TimelineView so a control change
        // redraws even while stopped.
        let cycles = LFOPreview.cyclesPerBar(rateMode: lfo.rateMode, rateHz: lfo.rateHz,
                                             division: lfo.division, bpm: engine.patternView.bpm)
        let shape = lfo.shape, polarity = lfo.polarity, offset = lfo.phaseOffset
        let enabled = lfo.enabled, playing = engine.isPlaying
        let synced = lfo.rateMode == .sync
        // Idle display does not redraw at refresh: nothing moves.
        TimelineView(.animation(minimumInterval: nil, paused: !playing)) { _ in
            let playhead = playing ? engine.lfoMonitor.barPosition : 0
            // start() resets synced LFOs to phase 0, so draw that while stopped.
            let phase = (!playing && synced) ? 0 : engine.lfoMonitor.phase(lfo: lfoIndex)
            let values = LFOPreview.curve(shape: shape, polarity: polarity, phaseOffset: offset,
                                          cyclesPerBar: cycles,
                                          phaseAtPlayhead: phase,
                                          playhead: playhead)
            Canvas { ctx, size in
                let w = size.width, h = size.height, pad = 6.0
                func y(_ v: Double) -> Double {
                    // BI -1...1 and UNI 0...1 both fill the height.
                    let unit = polarity == .unipolar ? v : (v + 1) / 2
                    return pad + (1 - unit) * (h - 2 * pad)
                }
                // Beat lines (4/4).
                for b in 1..<4 {
                    let x = w * Double(b) / 4
                    ctx.stroke(Path { $0.move(to: .init(x: x, y: 0)); $0.addLine(to: .init(x: x, y: h)) },
                               with: .color(.secondary.opacity(0.18)), lineWidth: 1)
                }
                // y(0) is the BI centre line or the UNI floor line.
                let ref = y(0)
                ctx.stroke(Path { $0.move(to: .init(x: 0, y: ref)); $0.addLine(to: .init(x: w, y: ref)) },
                           with: .color(.secondary.opacity(0.25)), lineWidth: 1)
                // Curve.
                var path = Path()
                for (i, v) in values.enumerated() {
                    let pt = CGPoint(x: w * Double(i) / Double(values.count - 1), y: y(v))
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                ctx.stroke(path, with: .color(Color.accentColor.opacity(enabled ? 1 : 0.35)), lineWidth: 2)
                // Playhead.
                if playing {
                    let x = w * playhead
                    ctx.stroke(Path { $0.move(to: .init(x: x, y: 0)); $0.addLine(to: .init(x: x, y: h)) },
                               with: .color(.orange), lineWidth: 1.5)
                }
            }
        }
        .frame(height: 90)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("LFO \(lfoIndex + 1) waveform over one bar")
    }
}
