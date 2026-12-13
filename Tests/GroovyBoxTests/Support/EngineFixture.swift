import Foundation
import Testing
@testable import GroovyBox

/// The `engine` fixture family (post-migration clean-up A, Task 6): whole
/// exports and live renders of the C++ engine. `made` follows ruling 6's
/// engine limitation: the schedule hashes the run's description (and, for a
/// live render, its edit per callback), not the configure closure's code.
enum EngineFixture {
    /// An export: one file (`.mix`, stored as `l` / `r`) or the stems,
    /// stored as their sum with each stem as its exact hash only (ruling
    /// 37). One schedule block: an export has no live edits (ruling 41).
    static func expectExport(_ key: String, cpp: [StereoBuffer], description: String,
                             sampleRate: Int = 44100, sourceLocation: SourceLocation = #_sourceLocation) {
        guard !cpp.isEmpty else {
            Issue.record("engine/\(key): no buffers", sourceLocation: sourceLocation)
            return
        }
        let c = series(cpp, description: description, sampleRate: sampleRate)
        Fixture.expect("engine", key, l: c.l, r: c.r, made: c.made, capture: .long, hashOnly: c.stems,
                       sourceLocation: sourceLocation)
    }

    /// What `expectExport` stores of `buffers`: the file (or the stems'
    /// sum), the stems, and `made`.
    static func series(_ b: [StereoBuffer], description: String, sampleRate: Int = 44100)
        -> (l: [Float], r: [Float], stems: [(name: String, samples: [Float])], made: FixtureMade) {
        var l: [Float], r: [Float]
        if b.count == 1 {
            (l, r) = (b[0].left, b[0].right)
        } else {
            let n = b.map { max($0.left.count, $0.right.count) }.max() ?? 0
            l = [Float](repeating: 0, count: n)
            r = [Float](repeating: 0, count: n)
            for s in b {
                for i in s.left.indices { l[i] += s.left[i] }
                for i in s.right.indices { r[i] += s.right[i] }
            }
        }
        let stems: [(name: String, samples: [Float])] = b.count == 1 ? [] : b.enumerated().flatMap { i, s in
            [("stem\(i).l", s.left), ("stem\(i).r", s.right)]
        }
        var sched = FixtureSchedule()
        sched.block(frames: l.count, adopts: description + ";files=\(b.count)")
        return (l, r, stems, sched.made(unit: "export", type: nil, sampleRate: sampleRate, input: ([], []),
                                        notes: description))
    }

    /// A live render: the schedule the script built while it rendered
    /// (one block per callback, its edits as flags).
    static func expectLive(_ key: String, cpp: (l: [Float], r: [Float]),
                           schedule: FixtureSchedule, description: String, sampleRate: Int = 44100,
                           sourceLocation: SourceLocation = #_sourceLocation) {
        Fixture.expect("engine", key, l: cpp.l, r: cpp.r,
                       made: schedule.made(unit: "live", type: nil, sampleRate: sampleRate, input: ([], []),
                                           notes: description),
                       capture: .long, sourceLocation: sourceLocation)
    }
}
