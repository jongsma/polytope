import Testing
import Foundation
@testable import GroovyBox

@Suite("TrackFXUIState Codable")
struct TrackFXUIStateCodableTests {

    private func isJSONBool(_ value: Any) -> Bool {
        CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
    }

    @Test("round-trips non-default values")
    func roundTrip() throws {
        var s = TrackFXUIState()
        s.filterOn = true
        s.filterType = 1
        s.filterFreq = 2345
        s.crushBits = 6
        s.delayType = 3
        s.dlSyncBBD = true
        s.reverbType = 2
        s.rvMix = 0.8
        let data = try JSONEncoder().encode(s)
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: data)
        #expect(decoded == s)
    }

    @Test("empty object decodes to defaults")
    func emptyDecodesToDefaults() throws {
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: Data("{}".utf8))
        #expect(decoded == TrackFXUIState())
    }

    @Test("a single present field overrides only that field")
    func partialDecode() throws {
        let json = #"{"filterOn": true, "filterFreq": 440}"#
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: Data(json.utf8))
        var expected = TrackFXUIState()
        expected.filterOn = true
        expected.filterFreq = 440
        #expect(decoded == expected)
    }

    @Test("unknown keys are ignored")
    func unknownKeys() throws {
        let json = #"{"filterOn": true, "someFutureKnob": 12}"#
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: Data(json.utf8))
        #expect(decoded.filterOn == true)
    }

    @Test("every stored property is encoded")
    func encodesEveryProperty() throws {
        let dict = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(TrackFXUIState())) as? [String: Any])
        let labels = Set(Mirror(reflecting: TrackFXUIState()).children.compactMap(\.label))
        #expect(Set(dict.keys) == labels)
    }

    @Test("every stored property is decoded (no field forgotten in init(from:))")
    func decodesEveryProperty() throws {
        let base = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(TrackFXUIState())) as? [String: Any])
        // Move every value away from its default. Decoding clamps to the UI
        // ranges, so try default + 1 first and default - 1 if that clamps
        // back onto the default.
        func decodedDict(_ dict: [String: Any]) throws -> [String: Any] {
            let data = try JSONSerialization.data(withJSONObject: dict)
            let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: data)
            return try #require(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
        }
        func bumped(_ delta: Double) -> [String: Any] {
            var out: [String: Any] = [:]
            for (key, value) in base {
                if isJSONBool(value) {
                    out[key] = !((value as? Bool) ?? false)
                } else if let d = value as? Double {
                    out[key] = d + delta
                }
            }
            return out
        }
        let up = bumped(1)
        let down = bumped(-1)
        #expect(up.count == base.count)
        let upRe = try decodedDict(up)
        let downRe = try decodedDict(down)
        for (key, original) in base {
            let changed = (upRe[key] as? NSNumber) != (original as? NSNumber)
                || (downRe[key] as? NSNumber) != (original as? NSNumber)
            #expect(changed, "field \(key) was not decoded")
        }
    }

    // MARK: - Hostile input

    private func hostileJSON(_ value: String) throws -> Data {
        let keys = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(TrackFXUIState())) as? [String: Any]).keys
        let body = keys.map { key -> String in
            let isBool = Mirror(reflecting: TrackFXUIState()).children
                .first { $0.label == key }.map { $0.value is Bool } ?? false
            return "\"\(key)\": \(isBool ? "true" : value)"
        }.joined(separator: ",")
        return Data("{\(body)}".utf8)
    }

    @Test("absurd values decode to values inside the UI ranges")
    func absurdValuesAreClamped() throws {
        for raw in ["1e300", "-1e300", "0"] {
            let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: hostileJSON(raw))
            #expect(decoded.clampedToUIRanges() == decoded, "raw \(raw): not inside ranges")
            #expect((0...5).contains(decoded.delayType))
            #expect((0...6).contains(decoded.reverbType))
            #expect((0...3).contains(decoded.filterType))
            #expect((1...44).contains(decoded.crushRate))
            #expect((1...16).contains(decoded.crushBits))
            #expect((1...16).contains(decoded.stutterLen))
            for d in [decoded.dlDivEuclid, decoded.dlDivBBD, decoded.dlDivPitch] {
                #expect(d >= 0 && Int(d) < DelayDivision.all.count)
            }
        }
        let big = try JSONDecoder().decode(TrackFXUIState.self, from: hostileJSON("1e300"))
        #expect(big.filterFreq == 20000)
        let small = try JSONDecoder().decode(TrackFXUIState.self, from: hostileJSON("-1e300"))
        #expect(small.filterFreq == 20)
    }

    @Test("absurd values do not trap when loaded and applied")
    @MainActor
    func absurdValuesDoNotTrapOnApply() throws {
        let engine = SequencerEngine()
        for raw in ["1e300", "-1e300", "0"] {
            let fx = try JSONDecoder().decode(TrackFXUIState.self, from: hostileJSON(raw))
            var preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
            for i in preset.tracks.indices { preset.tracks[i].fx = fx }
            engine.patternView.loadPreset(preset)
            engine.applyAllTrackFX()
        }
    }

    @Test("defaults are already inside the clamp ranges")
    func defaultsUnchangedByClamp() {
        #expect(TrackFXUIState().clampedToUIRanges() == TrackFXUIState())
    }
}
