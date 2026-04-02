import AVFoundation
import Foundation

final class AudioPlayer: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private var isPlaying = false

    private let bufferDone = DispatchSemaphore(value: 0)

    init() {
        format = AVAudioFormat(
            standardFormatWithSampleRate: Double(Const.sampleRate),
            channels: 2
        )!
        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: format)
    }

    func start() throws {
        try engine.start()
        playerNode.play()
        isPlaying = true
    }

    func stop() {
        isPlaying = false
        playerNode.stop()
        engine.stop()
        bufferDone.signal()
    }

    /// Schedule a bar for playback (non-blocking).
    func pushBar(_ samples: [Float]) {
        let frameCount = samples.count / 2
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(frameCount)
        ) else { return }

        buffer.frameLength = AVAudioFrameCount(frameCount)
        let left = buffer.floatChannelData![0]
        let right = buffer.floatChannelData![1]

        for i in 0..<frameCount {
            left[i] = samples[i * 2]
            right[i] = samples[i * 2 + 1]
        }

        playerNode.scheduleBuffer(buffer) { [weak self] in
            self?.bufferDone.signal()
        }
    }

    /// Block until the previously pushed bar finishes playing.
    func waitForBar() {
        bufferDone.wait()
    }

    /// Non-blocking check if the bar has finished.
    func isBarDone() -> Bool {
        bufferDone.wait(timeout: .now()) == .success
    }
}
