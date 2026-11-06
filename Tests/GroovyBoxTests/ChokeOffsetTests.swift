import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Chokes land at a sample offset (deferred like triggers), and can spare
/// voices that start at or after that offset in the same block.
@Suite("Choke offset")
struct ChokeOffsetTests {
    static let chokeFade = 180
    static let frames = 512

    static func voices() -> StreamingVoices {
        let setup = StreamedEngines.setup(engine: WaveguideEngine(), params: WaveguideEngine().defaultParams,
                                          drift: 0, trackName: "kick")
        let v = StreamingVoices(sampleRate: Const.sampleRate)
        v.publish(track: 0, setup: setup)
        return v
    }

    static func trigger(_ v: StreamingVoices, offset: Int) {
        v.addTrigger(track: 0, offset: offset, noteIndex: 7, velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)
    }

    /// Renders one block and returns track 0's left channel.
    static func block(_ v: StreamingVoices, _ events: (StreamingVoices) -> Void = { _ in }) -> [Float] {
        v.beginBlock()
        events(v)
        v.render(frames: frames, synthOffsets: nil, offsetStride: 0, offsetEngines: nil,
                 ramps: [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count))
        return Array(UnsafeBufferPointer(start: v.output(track: 0, channel: 0), count: frames))
    }

    @Test("a choke fades from its offset; samples before it are untouched")
    func chokeFadesFromOffset() {
        let control = Self.voices()
        let c1 = Self.block(control) { Self.trigger($0, offset: 0) }
        let c2 = Self.block(control)
        let choked = Self.voices()
        let a1 = Self.block(choked) { Self.trigger($0, offset: 0) }
        let a2 = Self.block(choked) { $0.addChoke(track: 0, offset: 200, spareSameOffset: false) }
        #expect(a1 == c1)
        #expect(Array(a2[0..<200]) == Array(c2[0..<200]))
        #expect(c2[(200 + Self.chokeFade)...].contains { $0 != 0 })
        #expect(a2[(200 + Self.chokeFade)...].allSatisfy { $0 == 0 })
        #expect(Self.block(choked).allSatisfy { $0 == 0 })
    }

    @Test("a voice started earlier in the block plays until the choke offset")
    func chokeOfVoiceStartedEarlierInBlock() {
        let control = Self.voices()
        let c = Self.block(control) { Self.trigger($0, offset: 10) }
        let choked = Self.voices()
        let a = Self.block(choked) {
            Self.trigger($0, offset: 10)
            $0.addChoke(track: 0, offset: 300, spareSameOffset: false)
        }
        #expect(c[10..<300].contains { $0 != 0 })
        #expect(Array(a[0..<300]) == Array(c[0..<300]))
        #expect(a[(300 + Self.chokeFade)...].allSatisfy { $0 == 0 })
    }

    @Test("spareSameOffset keeps a hit at the choke's offset playing")
    func spareSameOffset() {
        let control = Self.voices()
        let c1 = Self.block(control) { Self.trigger($0, offset: 100) }
        let c2 = Self.block(control)

        let spared = Self.voices()
        let s1 = Self.block(spared) {
            Self.trigger($0, offset: 100)
            $0.addChoke(track: 0, offset: 100, spareSameOffset: true)
        }
        let s2 = Self.block(spared)
        #expect(s1 == c1)
        #expect(s2 == c2)

        let cut = Self.voices()
        let k1 = Self.block(cut) {
            Self.trigger($0, offset: 100)
            $0.addChoke(track: 0, offset: 100, spareSameOffset: false)
        }
        #expect(Array(k1[0..<100]) == Array(c1[0..<100]))
        #expect(k1[(100 + Self.chokeFade)...].allSatisfy { $0 == 0 })
        #expect(Self.block(cut).allSatisfy { $0 == 0 })
    }

    @Test("spareSameOffset does not spare a voice ringing from an earlier block")
    func spareDoesNotSpareRinging() {
        let v = Self.voices()
        _ = Self.block(v) { Self.trigger($0, offset: 0) }
        let a = Self.block(v) { $0.addChoke(track: 0, offset: 0, spareSameOffset: true) }
        #expect(a[Self.chokeFade...].allSatisfy { $0 == 0 })
    }

    @Test("a choke past the block end is deferred and lands on its sample")
    func deferredChokeLands() {
        let control = Self.voices()
        let c1 = Self.block(control) { Self.trigger($0, offset: 0) }
        let c2 = Self.block(control)
        let choked = Self.voices()
        let a1 = Self.block(choked) {
            Self.trigger($0, offset: 0)
            $0.addChoke(track: 0, offset: 600, spareSameOffset: false)
        }
        let a2 = Self.block(choked)
        #expect(a1 == c1)
        #expect(Array(a2[0..<88]) == Array(c2[0..<88]))
        #expect(c2[(88 + Self.chokeFade)...].contains { $0 != 0 })
        #expect(a2[(88 + Self.chokeFade)...].allSatisfy { $0 == 0 })
    }

    @Test("a choke at a deferred trigger's offset cancels it (A10)")
    func chokeCancelsDeferredTrigger() {
        let control = Self.voices()
        _ = Self.block(control) { Self.trigger($0, offset: 600) }
        let c2 = Self.block(control)
        #expect(c2.contains { $0 != 0 }, "the deferred trigger sounds without the choke")
        let v = Self.voices()
        let a1 = Self.block(v) {
            Self.trigger($0, offset: 600)
            $0.addChoke(track: 0, offset: 600, spareSameOffset: false)
        }
        let a2 = Self.block(v)
        #expect(a1.allSatisfy { $0 == 0 })
        #expect(a2.allSatisfy { $0 == 0 }, "the choke cancels the deferred hit")
    }

    @Test("a deferred trigger fades at a later deferred choke (A10)")
    func deferredTriggerFadesAtLaterChoke() {
        let control = Self.voices()
        _ = Self.block(control) { Self.trigger($0, offset: 600) }
        let c2 = Self.block(control)
        let v = Self.voices()
        _ = Self.block(v) {
            Self.trigger($0, offset: 600)
            $0.addChoke(track: 0, offset: 700, spareSameOffset: false)
        }
        let a2 = Self.block(v)
        #expect(c2[88..<188].contains { $0 != 0 })
        #expect(Array(a2[88..<188]) == Array(c2[88..<188]))
        #expect(c2[(188 + Self.chokeFade)...].contains { $0 != 0 })
        #expect(a2[(188 + Self.chokeFade)...].allSatisfy { $0 == 0 })
    }

    @Test("a deferred trigger and choke keep their order")
    func deferredOrderKept() {
        let control = Self.voices()
        _ = Self.block(control) { Self.trigger($0, offset: 600) }
        let c2 = Self.block(control)
        let v = Self.voices()
        _ = Self.block(v) {
            Self.trigger($0, offset: 600)
            $0.addChoke(track: 0, offset: 600, spareSameOffset: true)
        }
        #expect(Self.block(v) == c2)
    }
}
