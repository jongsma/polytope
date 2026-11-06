import SwiftUI
import GroovyDSP

/// The envelope's shape for one full-velocity hit, drawn from the C++
/// envelope law itself (`gdsp_env_render_shape`, plan ruling 20), so the
/// drawing cannot drift from the sound. GATE is measured at the pattern's
/// tempo. Covers `max(GATE, A + D) + R` plus 10 %; the x axis is labelled
/// in ms. Read-only: no gestures. Dimmed while TRIGGER is None.
struct EnvelopeShapeView: View {
    let envelope: TriggerEnvelope
    let bpm: Double

    static let sampleRate = Const.sampleRate
    /// Longest drawing, in samples (about 24 s at 44.1 kHz).
    static let maxFrames = 1 << 20

    /// Samples drawn for `config` at `stepSamples`.
    static func frames(_ c: GDSPEnvConfig, stepSamples: Int) -> Int {
        let sr = Double(sampleRate)
        func n(_ ms: Float) -> Double { (Double(ms) * sr / 1000).rounded() }
        let gate = Double(c.gateSteps) * Double(stepSamples)
        let total = (max(gate, n(c.attackMs) + n(c.decayMs)) + n(c.releaseMs)) * 1.1
        return max(2, min(maxFrames, Int(total)))
    }

    /// One maximum per column across `width` columns.
    static func columns(_ c: GDSPEnvConfig, stepSamples: Int, width: Int) -> (levels: [Float], frames: Int) {
        let n = frames(c, stepSamples: stepSamples)
        var buf = [Float](repeating: 0, count: n)
        var cfg = c
        _ = buf.withUnsafeMutableBufferPointer { p in
            gdsp_env_render_shape(&cfg, Int32(stepSamples), Int32(sampleRate), p.baseAddress!, Int32(n))
        }
        let w = max(1, width)
        var cols = [Float](repeating: 0, count: w)
        for x in 0..<w {
            let a = x * n / w
            let b = max(a + 1, (x + 1) * n / w)
            var m: Float = 0
            for i in a..<min(b, n) { m = max(m, buf[i]) }
            cols[x] = m
        }
        return (cols, n)
    }

    var body: some View {
        // Observed reads: the drawing follows every knob.
        let config = envelope.gdspConfig()
        let active = envelope.isActive
        let step = SequencerPosition.stepSamples(bpm: bpm)
        let totalMs = Double(Self.frames(config, stepSamples: step)) * 1000 / Double(Self.sampleRate)
        VStack(alignment: .leading, spacing: 2) {
            Canvas { ctx, size in
                let w = Int(size.width.rounded())
                guard w > 1, size.height > 4 else { return }
                let cols = Self.columns(config, stepSamples: step, width: w).levels
                let inset: CGFloat = 2
                let h = size.height - 2 * inset
                var line = Path()
                for (x, v) in cols.enumerated() {
                    let p = CGPoint(x: CGFloat(x), y: inset + h * CGFloat(1 - v))
                    if x == 0 { line.move(to: p) } else { line.addLine(to: p) }
                }
                var fill = line
                fill.addLine(to: CGPoint(x: CGFloat(cols.count - 1), y: size.height))
                fill.addLine(to: CGPoint(x: 0, y: size.height))
                fill.closeSubpath()
                ctx.fill(fill, with: .color(Color.accentColor.opacity(0.15)))
                ctx.stroke(line, with: .color(Color.accentColor), lineWidth: 1.5)
            }
            .frame(height: 90)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .opacity(active ? 1 : 0.4)

            HStack {
                Text("0 ms")
                Spacer()
                Text(EnvelopeKnobs.msLabel(totalMs / 2))
                Spacer()
                Text(EnvelopeKnobs.msLabel(totalMs))
            }
            .font(.mono(.caption2))
            .foregroundStyle(.secondary)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Envelope shape")
        .accessibilityValue(active ? "One hit over \(EnvelopeKnobs.msLabel(totalMs))" : "Off, no trigger")
    }
}
