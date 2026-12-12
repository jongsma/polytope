import AVFoundation

/// The audio device seam under `SequencerEngine.start()` / `stop()`: the
/// app plays through `AVAudioEngineOutput`; tests set a `NullAudioOutput`
/// (`SequencerEngine.audioOutputForTesting`) and drive `renderBlock`
/// themselves, so the real start, stop and New Session paths run without
/// a device. UI thread only.
protocol AudioOutput: AnyObject {
    /// Master volume, applied after the render callback (the mixer).
    var volume: Float { get set }
    /// Start pulling audio: `render` is the callback body, called on the
    /// audio thread with the buffer list and frame count.
    func start(render: @escaping (UnsafeMutablePointer<AudioBufferList>, Int) -> Void) throws
    /// Stop pulling audio. Synchronous: no callback runs after it returns.
    func stop()
}

/// An `AVAudioEngine` with one stereo source node into the main mixer.
final class AVAudioEngineOutput: AudioOutput {
    private let audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    /// Starts the engine; a test seam to force a failed start.
    private let startEngine: (AVAudioEngine) throws -> Void

    init(startEngine: @escaping (AVAudioEngine) throws -> Void = { try $0.start() }) {
        self.startEngine = startEngine
    }

    var volume: Float {
        get { audioEngine.mainMixerNode.outputVolume }
        set { audioEngine.mainMixerNode.outputVolume = newValue }
    }

    /// Nodes attached to the engine (tests: a failed start leaves none).
    var attachedNodeCount: Int { audioEngine.attachedNodes.count }

    func start(render: @escaping (UnsafeMutablePointer<AudioBufferList>, Int) -> Void) throws {
        let format = AVAudioFormat(
            standardFormatWithSampleRate: Double(Const.sampleRate),
            channels: 2
        )!

        // A node left by an earlier start would render a second time.
        detachSourceNode()
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
            render(bufferList, Int(frameCount))
            return noErr
        }
        sourceNode = node

        audioEngine.attach(node)
        audioEngine.connect(node, to: audioEngine.mainMixerNode, format: format)
        do {
            try startEngine(audioEngine)
        } catch {
            // A failed start must not leave the node connected: the next
            // start would attach a second one, and both would render.
            detachSourceNode()
            throw error
        }
    }

    func stop() {
        audioEngine.stop()
        detachSourceNode()
    }

    private func detachSourceNode() {
        if let node = sourceNode {
            audioEngine.disconnectNodeOutput(node)
            audioEngine.detach(node)
        }
        sourceNode = nil
    }
}

/// No device: start and stop only record that they ran. Tests.
final class NullAudioOutput: AudioOutput {
    var volume: Float = 1
    private(set) var isRunning = false
    private(set) var startCount = 0

    func start(render: @escaping (UnsafeMutablePointer<AudioBufferList>, Int) -> Void) throws {
        isRunning = true
        startCount += 1
    }

    func stop() { isRunning = false }
}
