import Foundation

/// Notes for the export window: a synced LFO whose cycle does not divide the
/// export length jumps at the loop seam.
enum ExportLFOFit {
    /// One line per active synced LFO whose cycle does not fit `exportSteps`
    /// (the whole file length, steps * repetitions), in LFO order.
    static func notes(lfos: [LFO], exportSteps: Int) -> [String] {
        var lines: [String] = []
        for (index, lfo) in lfos.enumerated() {
            guard lfo.enabled, lfo.rateMode == .sync,
                  lfo.bindings.contains(where: { $0.enabled && $0.amount != 0 })
            else { continue }
            let cycles = Double(exportSteps) * lfo.division.cyclesPerBeat / 4
            if abs(cycles - cycles.rounded()) < 1e-9 { continue }
            let k = Int((4 / lfo.division.cyclesPerBeat).rounded())
            lines.append("LFO \(index + 1) runs \(lfo.division.displayName): export a multiple of \(k) steps to loop seamlessly")
        }
        return lines
    }
}
