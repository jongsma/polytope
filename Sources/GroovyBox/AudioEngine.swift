import Foundation
import SwiftUI

/// Main audio engine that manages the pattern and bridges to Python
@Observable
final class AudioEngine: @unchecked Sendable {
    private var bridge: AudioBridge?
    private var player: AudioPlayer?
    private var playbackTask: Task<Void, Never>?
    private var stepTimer: Timer?
    private var patternDirty = false

    var pattern: Pattern
    var isPlaying = false
    var currentStep = -1

    var isReady: Bool { bridge?.pythonReady ?? false }

    init(pattern: Pattern = Pattern()) {
        self.pattern = pattern
    }

    /// Initialize the Python bridge and load default synth params.
    func initBridge() {
        guard bridge == nil else { return }
        bridge = AudioBridge()
        bridge?.loadDefaults(pattern)
    }

    // MARK: - Playback Control

    func togglePlayback() {
        isPlaying ? stop() : play()
    }

    func play() {
        guard isReady else { return }
        isPlaying = true

        if player == nil {
            player = AudioPlayer()
        }

        do {
            try player?.start()
        } catch {
            print("Failed to start audio: \(error)")
            isPlaying = false
            return
        }

        // Per-step rendering: render 1 step ahead of the playhead.
        // Changes take effect on the very next step.
        playbackTask = Task.detached { [weak self] in
            guard let self = self, self.isPlaying else { return }

            var step = 0

            // Render and push first step, then start timer
            guard let firstStep = self.bridge?.renderStep(self.pattern, step: step)
            else { return }
            self.player?.pushBar(firstStep)
            DispatchQueue.main.async {
                self.currentStep = 0
                self.startStepTimer()
            }

            // Pre-render step 1 while step 0 plays
            step = 1
            var nextStep = self.bridge?.renderStep(self.pattern, step: step)

            while self.isPlaying {
                // Wait for current step to finish
                self.player?.waitForBar()
                guard self.isPlaying else { break }

                // Push the pre-rendered step
                if let audio = nextStep {
                    self.player?.pushBar(audio)
                }

                // Advance and render next step with LATEST pattern state
                step = (step + 1) % Const.steps
                nextStep = self.bridge?.renderStep(self.pattern, step: step)
            }
        }
    }

    func stop() {
        isPlaying = false
        stepTimer?.invalidate()
        stepTimer = nil
        playbackTask?.cancel()
        playbackTask = nil
        player?.stop()
        currentStep = -1
    }

    private func startStepTimer() {
        stepTimer?.invalidate()
        let stepDuration = 60.0 / pattern.bpm / 4.0 // 16th note duration
        currentStep = 0
        stepTimer = Timer.scheduledTimer(withTimeInterval: stepDuration, repeats: true) { [weak self] _ in
            guard let self = self, self.isPlaying else { return }
            self.currentStep = (self.currentStep + 1) % Const.steps
        }
    }

    // MARK: - Pattern Manipulation

    func toggleStep(track: String, step: Int) {
        pattern.toggleStep(track: track, step: step)
        patternDirty = true
    }

    func setBPM(_ bpm: Double) {
        pattern.bpm = bpm
        patternDirty = true
    }

    func setGroove(_ grooveName: String) {
        pattern.setGroove(grooveName)
        patternDirty = true
    }

    func randomize() {
        bridge?.randomize(pattern)
        patternDirty = true
    }

    func clearPattern() {
        for track in Const.tracks {
            pattern.steps[track] = Array(repeating: false, count: Const.steps)
        }
        patternDirty = true
    }
}
