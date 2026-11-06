import Testing
import Foundation
import AVFoundation
@testable import GroovyBox
import GroovyDSP

/// The C++ recording ring through its Swift wrapper (live recording,
/// `docs/plans/2026-11-04-live-recording-plan.md` Task 1).
@Suite("Recording tap")
struct RecordingTapTests {

    /// A two-channel buffer list over owned storage, for `capture`.
    final class Block {
        let left: UnsafeMutablePointer<Float>
        let right: UnsafeMutablePointer<Float>
        let ablRaw: UnsafeMutableRawPointer
        let abl: UnsafeMutablePointer<AudioBufferList>
        let frames: Int

        init(frames: Int, left fillL: (Int) -> Float, right fillR: (Int) -> Float) {
            self.frames = frames
            left = .allocate(capacity: frames)
            right = .allocate(capacity: frames)
            for i in 0..<frames { left[i] = fillL(i); right[i] = fillR(i) }
            let size = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
            ablRaw = .allocate(byteCount: size, alignment: MemoryLayout<AudioBufferList>.alignment)
            abl = ablRaw.bindMemory(to: AudioBufferList.self, capacity: 1)
            abl.pointee.mNumberBuffers = 2
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            let bytes = UInt32(frames * MemoryLayout<Float>.size)
            bufs[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(left))
            bufs[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(right))
        }

        convenience init(frames: Int, value: Float) {
            self.init(frames: frames, left: { _ in value }, right: { _ in value })
        }

        deinit { left.deallocate(); right.deallocate(); ablRaw.deallocate() }
    }

    /// Read up to `max` frames out of the tap.
    static func read(_ tap: RecordingTap, max: Int) -> (l: [Float], r: [Float]) {
        var l = [Float](repeating: 0, count: max)
        var r = [Float](repeating: 0, count: max)
        let n = l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                tap.read(intoLeft: lp.baseAddress!, right: rp.baseAddress!, maxFrames: max)
            }
        }
        return (Array(l[0..<n]), Array(r[0..<n]))
    }

    @Test("the ring round-trips samples across the wrap")
    func ringRoundTripsAcrossTheWrap() {
        let tap = RecordingTap(capacityFrames: 1024)
        #expect(tap.capacity == 1024)
        tap.request(true)
        tap.setGain(1)
        for round in 0..<2 {
            let base = round * 700
            let block = Block(frames: 700, left: { Float(base + $0) }, right: { -Float(base + $0) })
            tap.capture(block.abl, frameCount: 700)
            #expect(tap.available == 700)
            let out = Self.read(tap, max: 700)
            #expect(out.l.count == 700)
            #expect(out.l == (0..<700).map { Float(base + $0) }, "round \(round) left")
            #expect(out.r == (0..<700).map { -Float(base + $0) }, "round \(round) right")
        }
    }

    @Test("capture applies the gain")
    func captureAppliesGain() {
        let tap = RecordingTap(capacityFrames: 1024)
        tap.request(true)
        tap.setGain(0.5)
        let block = Block(frames: 300, left: { sin(Float($0) * 0.1) }, right: { cos(Float($0) * 0.07) })
        tap.capture(block.abl, frameCount: 300)
        let out = Self.read(tap, max: 300)
        #expect(out.l == (0..<300).map { 0.5 * block.left[$0] })
        #expect(out.r == (0..<300).map { 0.5 * block.right[$0] })
    }

    @Test("capture records only while requested")
    func capturesOnlyWhileRequested() {
        let tap = RecordingTap(capacityFrames: 4096)
        let block = Block(frames: 256, value: 0.25)
        tap.capture(block.abl, frameCount: 256)
        #expect(tap.available == 0)
        #expect(tap.stopAcks == 0)

        tap.request(true)
        tap.setGain(0.5)
        #expect(tap.isRequested)
        tap.capture(block.abl, frameCount: 256)
        #expect(tap.available == 256)
        let out = Self.read(tap, max: 4096)
        #expect(out.l == [Float](repeating: 0.125, count: 256))
        #expect(out.r == [Float](repeating: 0.125, count: 256))

        tap.request(false)
        #expect(!tap.isRequested)
        tap.capture(block.abl, frameCount: 256)
        #expect(tap.available == 0)
        #expect(tap.writeCounter == 256)
        #expect(tap.stopAcks == 1)
        #expect(tap.capturedFrames == 256)
    }

    @Test("a full ring stops capturing and flags the overflow")
    func overflowStopsCapturing() {
        let tap = RecordingTap(capacityFrames: 1024)
        tap.request(true)
        let block = Block(frames: 256, value: 0.5)
        for _ in 0..<4 { tap.capture(block.abl, frameCount: 256) }
        #expect(!tap.overflowed)
        #expect(tap.available == 1024)
        tap.capture(block.abl, frameCount: 256)
        #expect(tap.overflowed)
        #expect(tap.available == 1024)
        #expect(tap.stopAcks == 1)
        tap.capture(block.abl, frameCount: 256)
        #expect(tap.available == 1024)
        #expect(tap.stopAcks == 1)
        #expect(tap.capturedFrames == 1024)

        tap.clearOverflow()
        #expect(Self.read(tap, max: 2048).l.count == 1024)
        tap.capture(block.abl, frameCount: 256)
        #expect(!tap.overflowed)
        #expect(tap.available == 256)
    }

    @Test("read stops at its limit; discard drops the rest")
    func readStopsAtALimit() {
        let tap = RecordingTap(capacityFrames: 4096)
        tap.request(true)
        let block = Block(frames: 1000, left: { Float($0) }, right: { Float($0) })
        tap.capture(block.abl, frameCount: 1000)
        let before = tap.readCounter
        let out = Self.read(tap, max: 300)
        #expect(out.l.count == 300)
        #expect(tap.readCounter &- before == 300)
        #expect(tap.available == 700)
        tap.discard()
        #expect(tap.available == 0)
        #expect(tap.readCounter == tap.writeCounter)
    }

    @Test("capture leaves the output buffer untouched")
    func captureLeavesTheOutputUntouched() {
        let tap = RecordingTap(capacityFrames: 1024)
        tap.request(true)
        tap.setGain(0.5)
        let block = Block(frames: 512, left: { sin(Float($0) * 0.3) }, right: { Float($0) / 512 })
        let beforeL = (0..<512).map { block.left[$0].bitPattern }
        let beforeR = (0..<512).map { block.right[$0].bitPattern }
        tap.capture(block.abl, frameCount: 512)
        #expect(tap.available == 512)
        #expect((0..<512).map { block.left[$0].bitPattern } == beforeL)
        #expect((0..<512).map { block.right[$0].bitPattern } == beforeR)
    }
}
