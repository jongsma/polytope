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
/// Re-recorded for the velocity curve (velocity editing item); full-velocity identity is `VelocityIdentityTests`.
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

    /// `pin`: the test's name for its `HashPin` (FX to C++ item 4 re-record).
    static func run(_ name: String, _ json: Data, steps: Int, output: OfflineRender.Output,
                    mix: UInt64 = 0, stems: [String: UInt64] = [:], pin: String,
                    oldMix: UInt64? = nil, oldStems: [String: UInt64] = [:]) throws {
        let p = try loadedPattern(json)
        #expect(p.masterLength == steps)
        func render() -> [StereoBuffer] {
            ExportTestSupport.render(pattern: p, trackIndices: Array(p.tracks.indices),
                                     steps: steps, dry: false, tail: .ringOut, output: output)
        }
        let b = render()
        HashPin.expectLegacyDifference(pin, new: b, oldHash: oldMix, oldHashes: oldStems,
                                       legacy: HashPin.legacy { render() })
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

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func old16Mix() throws {
        try Self.run("old16 mix", Self.old16(), steps: 16, output: .mix,
                      mix: 0xc487_ace0_0098_a2e7, pin: "TrackLengthIdentityTests.old16Mix",
                      oldMix: 0x722a_470d_1030_289a)
    }

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func old16Stems() throws {
        try Self.run("old16 stems", Self.old16(), steps: 16, output: .stems,
                      stems: [
            "kick": 0xbbcd_f9c1_6e0f_ed15,
            "snare": 0xc0c4_e177_e131_c091,
            "hihat": 0x6059_6992_3372_553d,
            "openhat": 0x76e8_0ac9_03d7_6ec5,
            "clap": 0x742a_fafd_5f1b_2de2,
            "bass": 0x0295_7dfe_d239_2ce5,
        ], pin: "TrackLengthIdentityTests.old16Stems", oldStems: [
            "kick": 0xc2b8_af49_e60a_717d,
            "snare": 0x1deb_1ac3_cb7b_65f1,
            "hihat": 0x9917_8cf2_ab36_97d5,
            "openhat": 0xa502_5ad5_b12b_5075,
            "clap": 0x50f5_5d69_0ee1_098a,
            "bass": 0xbbab_48b5_c594_bb09,
        ])
    }

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func old32Mix() throws {
        try Self.run("old32 mix", Self.old32(), steps: 32, output: .mix,
                      mix: 0xb79e_fa33_bae5_4175, pin: "TrackLengthIdentityTests.old32Mix",
                      oldMix: 0x903c_7db5_40c8_2711)
    }

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func old32Stems() throws {
        try Self.run("old32 stems", Self.old32(), steps: 32, output: .stems,
                      stems: [
            "kick": 0x70a4_4db9_adf7_86e1,
            "snare": 0xf840_0966_27d6_8055,
            "hihat": 0xb5b8_85a2_0e83_91a5,
            "openhat": 0xa893_b720_83c7_cdd9,
            "clap": 0x77db_3d86_e922_6821,
            "bass": 0xd246_10d0_9803_3f25,
        ], pin: "TrackLengthIdentityTests.old32Stems", oldStems: [
            "kick": 0x674e_e8d0_d69b_4265,
            "snare": 0x9959_5a74_c66f_594d,
            "hihat": 0x7fe8_38d3_e390_79e5,
            "openhat": 0xca21_0bcc_187b_2621,
            "clap": 0x7b06_8413_4209_926d,
            "bass": 0x05a1_7281_e1cd_2a4d,
        ])
    }
}
