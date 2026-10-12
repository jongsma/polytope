import Foundation

struct DelayDivision {
    let name: String
    let beats: Double  // 1 beat = 1 quarter note

    static let all: [DelayDivision] = [
        DelayDivision(name: "1/32",  beats: 0.125),
        DelayDivision(name: "1/16T", beats: 1.0 / 6.0),
        DelayDivision(name: "1/16",  beats: 0.25),
        DelayDivision(name: "1/16D", beats: 0.375),
        DelayDivision(name: "1/8T",  beats: 1.0 / 3.0),
        DelayDivision(name: "1/8",   beats: 0.5),
        DelayDivision(name: "1/8D",  beats: 0.75),
        DelayDivision(name: "1/4T",  beats: 2.0 / 3.0),
        DelayDivision(name: "1/4",   beats: 1.0),
        DelayDivision(name: "1/4D",  beats: 1.5),
        DelayDivision(name: "1/2T",  beats: 4.0 / 3.0),
        DelayDivision(name: "1/2",   beats: 2.0),
        DelayDivision(name: "1/2D",  beats: 3.0),
        DelayDivision(name: "1 bar", beats: 4.0),
        DelayDivision(name: "2 bar", beats: 8.0),
        DelayDivision(name: "4 bar", beats: 16.0),
        DelayDivision(name: "8 bar", beats: 32.0),
    ]

    static func msAt(index: Int, bpm: Double) -> Double {
        let idx = max(0, min(all.count - 1, index))
        let beatMs = 60_000.0 / max(bpm, 1)
        return all[idx].beats * beatMs
    }

    /// Effective delay time in ms under LFO modulation. Unsynced: the
    /// `dlTime` offset moves `baseMs` along the type's TIME knob. Synced:
    /// the division offset steps the division index (the TIME offset is
    /// ignored, its knob is hidden). Zero offsets return `baseMs` exactly.
    /// Audio-thread safe.
    static func modulatedMs(baseMs: Double, sync: Bool, div: Double, bpm: Double,
                            timeOffset: Double, divOffset: Double,
                            delayType: Int, divTarget: ModTarget) -> Double {
        if sync {
            guard divOffset != 0 else { return baseMs }
            let idx = divTarget.modulated(div, by: divOffset, delayType: delayType)
            return msAt(index: Int(idx), bpm: bpm)
        }
        return ModTarget.dlTime.modulated(baseMs, by: timeOffset, delayType: delayType)
    }

    static func label(index: Int, bpm: Double) -> String {
        let idx = max(0, min(all.count - 1, index))
        let ms = msAt(index: idx, bpm: bpm)
        return "\(all[idx].name) (\(Int(ms.rounded())) ms)"
    }
}
