import Testing
import Foundation
import AVFoundation
@testable import GroovyBox

@Suite("Pipeline Tests")
struct PipelineTests {

    /// Helper to create a stereo AudioBufferList suitable for testing.
    private static func withStereoABL(
        frameCount: Int,
        body: (UnsafeMutablePointer<AudioBufferList>,
               UnsafeMutablePointer<Float>,
               UnsafeMutablePointer<Float>) -> Void
    ) {
        let leftBuf = UnsafeMutablePointer<Float>.allocate(capacity: frameCount)
        let rightBuf = UnsafeMutablePointer<Float>.allocate(capacity: frameCount)
        leftBuf.initialize(repeating: 0, count: frameCount)
        rightBuf.initialize(repeating: 0, count: frameCount)
        defer { leftBuf.deallocate(); rightBuf.deallocate() }

        let byteSize = UInt32(frameCount * MemoryLayout<Float>.size)
        // AudioBufferList has 1 AudioBuffer inline; we need space for 2
        let ablSize = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: ablSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawPtr.deallocate() }
        let ablPtr = rawPtr.bindMemory(to: AudioBufferList.self, capacity: 1)
        ablPtr.pointee.mNumberBuffers = 2

        // Write buffer descriptors via UnsafeMutableAudioBufferListPointer
        let bufs = UnsafeMutableAudioBufferListPointer(ablPtr)
        bufs[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize,
                              mData: UnsafeMutableRawPointer(leftBuf))
        bufs[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize,
                              mData: UnsafeMutableRawPointer(rightBuf))

        body(ablPtr, leftBuf, rightBuf)
    }

    @Test("Pipeline produces non-silent output for active pattern")
    func nonSilentOutput() {
        var pattern = SequencerPattern()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].gain = 1.0
        pattern.tracks[0].velocities[0] = 1.0

        var position = SequencerPosition()
        position.reset(bpm: 120)
        position.step = -1
        position.sampleInStep = position.stepSamples
        var voicePool = VoicePool()
        var needsSwap = false
        var currentStep = -1
        var trackFX = (0..<Const.tracks.count).map { _ in FXState() }
        var masterFX = FXState()
        let tc = Const.tracks.count
        let frameCount = 1024
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var tempBuf = [Float](repeating: 0, count: frameCount)
        var panBufL = [Float](repeating: 0, count: frameCount)
        var panBufR = [Float](repeating: 0, count: frameCount)
        var masterBufL = [Float](repeating: 0, count: frameCount)
        var masterBufR = [Float](repeating: 0, count: frameCount)
        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }

        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: ["kick": PitchSweepDrum().defaultParams])

        Self.withStereoABL(frameCount: frameCount) { ablPtr, leftPtr, _ in
            sequencerRender(
                buffer: ablPtr, frameCount: frameCount,
                position: &position, pattern: &pattern,
                pendingPattern: pattern, needsSwap: &needsSwap,
                voicePool: &voicePool, sampleCache: cache,
                currentStep: &currentStep, trackFX: &trackFX,
                masterFX: &masterFX, trackBufL: &trackBufL,
                trackBufR: &trackBufR, tempBuf: &tempBuf,
                panBufL: &panBufL, panBufR: &panBufR,
                masterL: &masterBufL, masterR: &masterBufR,
                fadeRamp: fadeRamp
            )

            var peak: Float = 0
            for i in 0..<frameCount { peak = max(peak, abs(leftPtr[i])) }
            #expect(peak > 0.001, "Pipeline should produce non-silent output, got peak \(String(describing: peak))")
        }
    }

    @Test("Pipeline output is bounded to [-1, 1]")
    func outputBounded() {
        var pattern = SequencerPattern()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[0].gain = 5.0

        var position = SequencerPosition()
        position.reset(bpm: 120)
        position.step = -1
        position.sampleInStep = position.stepSamples
        var voicePool = VoicePool()
        var needsSwap = false
        var currentStep = -1
        var trackFX = (0..<Const.tracks.count).map { _ in FXState() }
        var masterFX = FXState()
        let tc = Const.tracks.count
        let frameCount = 1024
        var trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: frameCount) }
        var tempBuf = [Float](repeating: 0, count: frameCount)
        var panBufL = [Float](repeating: 0, count: frameCount)
        var panBufR = [Float](repeating: 0, count: frameCount)
        var masterBufL = [Float](repeating: 0, count: frameCount)
        var masterBufR = [Float](repeating: 0, count: frameCount)
        let fs = VoicePool.fadeSamples
        let fadeRamp = (0..<fs).map { Float(fs - $0) / Float(fs) }

        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: ["kick": PitchSweepDrum().defaultParams])

        Self.withStereoABL(frameCount: frameCount) { ablPtr, leftPtr, rightPtr in
            sequencerRender(
                buffer: ablPtr, frameCount: frameCount,
                position: &position, pattern: &pattern,
                pendingPattern: pattern, needsSwap: &needsSwap,
                voicePool: &voicePool, sampleCache: cache,
                currentStep: &currentStep, trackFX: &trackFX,
                masterFX: &masterFX, trackBufL: &trackBufL,
                trackBufR: &trackBufR, tempBuf: &tempBuf,
                panBufL: &panBufL, panBufR: &panBufR,
                masterL: &masterBufL, masterR: &masterBufR,
                fadeRamp: fadeRamp
            )

            for i in 0..<frameCount {
                #expect(abs(leftPtr[i]) <= 1.0)
                #expect(abs(rightPtr[i]) <= 1.0)
            }
        }
    }
}
