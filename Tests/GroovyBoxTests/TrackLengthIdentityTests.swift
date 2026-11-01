import Testing
import Foundation
@testable import GroovyBox

/// Bit-identity guard for the track-length / pages feature. Each case builds
/// an OLD (pre-track-length) session file from legacy keys only, runs it
/// through the real load path (JSON -> `GroovyPreset.decode` -> `loadPreset`)
/// and exports it through the app's offline path. The raw Float bit patterns
/// are hashed (FNV-1a 64, `FMBitIdentityTests.fnv`) against constants recorded
/// on the base commit `d1ea047`, before any `Sources/` change of the feature.
/// A deliberate sound change must re-record them (run the suite, copy the
/// printed hashes). The hashes also depend on the platform libm, so an OS or
/// toolchain update can move them with no code change: re-check fidelity,
/// then re-record, as for `FMBitIdentityTests`.
///
/// The guard covers the loaded pattern (`pending`) rendered on a fresh engine
/// with default params; it does not cover the file's params, FX or master bus.
/// Stems are hashed one per track, keyed by the stem name.
///
/// The mix hashes read `Preferences.shared.safetyClipCeiling`; no test writes
/// it, so the results stay deterministic.
@Suite("Track length identity")
@MainActor
struct TrackLengthIdentityTests {
    // MARK: Fixtures (legacy keys only, so later format changes cannot leak in)

    static func track(_ name: String, stepCount: Int, steps: [Bool],
                      velocities: [Int: Double] = [:], notes: [Int: String] = [:],
                      patternOffset: Int = 0, panSpread: Double = 0, timbreDrift: Double = 0,
                      rhythmMode: [String: Any]) -> [String: Any] {
        var vel = [Double](repeating: 1.0, count: stepCount)
        for (i, v) in velocities { vel[i] = v }
        var nt = [String](repeating: "C2", count: stepCount)
        for (i, n) in notes { nt[i] = n }
        return [
            "name": name, "steps": steps, "velocities": vel, "gain": 1.0,
            "muted": false, "soloed": false, "notes": nt,
            "patternOffset": patternOffset, "panSpread": panSpread, "pan": 0.0,
            "timbreDrift": timbreDrift, "rhythmMode": rhythmMode,
            "synthParams": [String: Double](), "engineName": "",
        ]
    }

    static func manual(_ name: String, stepCount: Int, on: [Int],
                       velocities: [Int: Double] = [:], notes: [Int: String] = [:]) -> [String: Any] {
        var steps = [Bool](repeating: false, count: stepCount)
        for i in on { steps[i] = true }
        return track(name, stepCount: stepCount, steps: steps, velocities: velocities,
                     notes: notes, rhythmMode: ["type": "manual"])
    }

    static func padded(_ a: [Bool], to n: Int) -> [Bool] {
        a.count >= n ? Array(a.prefix(n)) : a + [Bool](repeating: false, count: n - a.count)
    }

    static func oldSessionJSON(stepCount: Int, groove: String, tracks: [[String: Any]]) -> Data {
        let root: [String: Any] = [
            "version": 1, "bpm": 120.0, "groove": groove,
            "stepCount": stepCount, "tracks": tracks,
        ]
        return try! JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    static func old16() -> Data {
        let n = 16
        // Phase: source with 4 and 12 on, offset 3.
        var source = [Bool](repeating: false, count: n)
        source[4] = true; source[12] = true
        let phase = PhaseGenerator(source: source, offset: 3)
        // Euclidean k5 n16 rotated right by 2.
        let e = EuclideanGenerator(k: 5, n: 16).generate()
        let hat = Array(e.suffix(2) + e.prefix(n - 2))
        // Mismatched Euclidean k3 n7, padded to 16.
        let open = padded(EuclideanGenerator(k: 3, n: 7).generate(), to: n)
        // Mismatched Polyrhythm (max 8 vs 16).
        let poly = PolyrhythmGenerator(k1: 3, n1: 8, k2: 2, n2: 6)
        let clap = padded(poly.generateMultiStem().combined, to: n)
        return oldSessionJSON(stepCount: n, groove: "Swing 65%", tracks: [
            manual("kick", stepCount: n, on: [0, 4, 8, 12],
                   velocities: [0: 1.0, 4: 0.8, 8: 0.9, 12: 0.7]),
            track("snare", stepCount: n, steps: phase.generate(), velocities: [4: 0.9, 12: 1.0],
                  timbreDrift: 0.3,
                  rhythmMode: ["type": "phase", "source": source, "offset": 3]),
            track("hihat", stepCount: n, steps: hat, patternOffset: 2,
                  rhythmMode: ["type": "euclidean", "k": 5, "n": 16]),
            track("openhat", stepCount: n, steps: open,
                  rhythmMode: ["type": "euclidean", "k": 3, "n": 7]),
            track("clap", stepCount: n, steps: clap, panSpread: 0.5, timbreDrift: 0.3,
                  rhythmMode: ["type": "polyrhythm", "k1": 3, "n1": 8, "k2": 2, "n2": 6]),
            manual("bass", stepCount: n, on: [0, 3, 8, 11],
                   notes: [0: "C2", 3: "C2", 8: "G2", 11: "G2"]),
        ])
    }

    static func old32() -> Data {
        let n = 32
        let kick = EuclideanGenerator(k: 7, n: 32).generate()
        let hats = Array(stride(from: 0, to: 32, by: 2))
        var hatVel: [Int: Double] = [:]
        for (j, s) in hats.enumerated() { hatVel[s] = j % 2 == 0 ? 0.6 : 0.8 }
        return oldSessionJSON(stepCount: n, groove: "Straight", tracks: [
            track("kick", stepCount: n, steps: kick,
                  rhythmMode: ["type": "euclidean", "k": 7, "n": 32]),
            manual("snare", stepCount: n, on: [4, 12, 20, 28]),
            manual("hihat", stepCount: n, on: hats, velocities: hatVel),
            manual("openhat", stepCount: n, on: [14, 30]),
            manual("clap", stepCount: n, on: [28]),
            manual("bass", stepCount: n, on: [0, 16, 19, 24],
                   notes: [0: "C2", 16: "G2", 19: "G2", 24: "C2"]),
        ])
    }

    /// Real load path: decode, load into a fresh engine's pattern view.
    static func loadedPattern(_ json: Data) throws -> SequencerPattern {
        let preset = try GroovyPreset.decode(from: json)
        let engine = SequencerEngine()
        engine.patternView.loadPreset(preset)
        return engine.patternView.pending
    }

    static func run(_ name: String, _ json: Data, steps: Int, output: OfflineRender.Output,
                    mix: UInt64 = 0, stems: [String: UInt64] = [:]) throws {
        let p = try loadedPattern(json)
        #expect(p.masterLength == steps)
        let b = ExportTestSupport.render(pattern: p, trackIndices: Array(p.tracks.indices),
                                         steps: steps, dry: false, tail: .ringOut, output: output)
        CleanupRenderIdentityTests.expectAudible(name, b)
        if output == .mix {
            CleanupRenderIdentityTests.check(name, b, mix)
        } else {
            #expect(Set(b.map(\.name)) == Set(stems.keys), "\(name): stem names \(b.map(\.name))")
            for buf in b {
                CleanupRenderIdentityTests.check("\(name) \(buf.name)", [buf], stems[buf.name] ?? 0)
            }
        }
    }

    /// The loaded old16 keeps the clap's panned stems, which the callback and
    /// the drift publisher read (asserted on stems, not on rhythmMode).
    @Test func old16ClapKeepsStems() throws {
        let p = try Self.loadedPattern(Self.old16())
        let clap = try #require(p.tracks[try #require(p.trackIndex(for: "clap"))])
        #expect(clap.stemA != nil && clap.stemB != nil)
        #expect(clap.panSpread == 0.5)
        let b = ExportTestSupport.render(pattern: p, trackIndices: Array(p.tracks.indices),
                                         steps: 16, dry: false, tail: .ringOut, output: .stems)
        let stem = try #require(b.first { $0.name == "clap" })
        #expect(stem.left != stem.right)
    }

    @Test func old16Mix() throws {
        try Self.run("old16 mix", Self.old16(), steps: 16, output: .mix,
                      mix: 0x5ad1_5b2b_dd1b_02f5)
    }

    @Test func old16Stems() throws {
        try Self.run("old16 stems", Self.old16(), steps: 16, output: .stems,
                      stems: [
            "kick": 0xbb0f_33c7_98c8_c2a5,
            "snare": 0x4ffb_5316_3e1d_5f35,
            "hihat": 0xd52e_8425_0103_efbd,
            "openhat": 0x0371_efb4_4ebb_0cd5,
            "clap": 0x2adf_2e83_2750_57c7,
            "bass": 0x96b5_9d37_314b_e2f9,
        ])
    }

    @Test func old32Mix() throws {
        try Self.run("old32 mix", Self.old32(), steps: 32, output: .mix,
                      mix: 0x2c2f_d267_aa56_9b45)
    }

    @Test func old32Stems() throws {
        try Self.run("old32 stems", Self.old32(), steps: 32, output: .stems,
                      stems: [
            "kick": 0x6051_5033_d47b_c045,
            "snare": 0xed27_940a_e021_f7c5,
            "hihat": 0xba23_d753_a05f_c84d,
            "openhat": 0x2c16_79cf_5b12_c815,
            "clap": 0x3e44_a095_a985_2e71,
            "bass": 0xcaf1_a820_89f7_13c5,
        ])
    }
}
