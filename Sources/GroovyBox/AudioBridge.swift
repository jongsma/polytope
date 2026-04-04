import Foundation
import PythonKit

@Observable
final class AudioBridge: @unchecked Sendable {
    var sequencer: PythonObject?
    private var np: PythonObject?
    private(set) var pythonReady = false

    // Python requires all calls on the exact same OS thread.
    // A dedicated thread + run loop ensures this.
    private var pythonThread: Thread?
    private var pythonRunLoop: CFRunLoop?
    private let readySemaphore = DispatchSemaphore(value: 0)

    init() {
        let thread = Thread { [weak self] in
            self?.pythonRunLoop = CFRunLoopGetCurrent()
            self?.setupPython()
            self?.readySemaphore.signal()
            // Keep thread alive
            while true {
                CFRunLoopRunInMode(.defaultMode, 1.0, true)
            }
        }
        thread.name = "com.groovybox.python"
        thread.start()
        pythonThread = thread
        readySemaphore.wait()
    }

    /// Execute a block on the Python thread and return the result.
    func onPythonThread<T>(_ work: @escaping () -> T) -> T {
        var result: T!
        let sem = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(pythonRunLoop!, CFRunLoopMode.defaultMode.rawValue) {
            result = work()
            sem.signal()
        }
        CFRunLoopWakeUp(pythonRunLoop!)
        sem.wait()
        return result
    }

    // MARK: - Python Setup

    private func setupPython() {
        let sys = Python.import("sys")

        // Add venv site-packages to sys.path
        var searchDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<5 {
            let candidate = searchDir.appendingPathComponent("venv/lib")
            if FileManager.default.fileExists(atPath: candidate.path) {
                if let pythonDir = try? FileManager.default.contentsOfDirectory(
                    at: candidate, includingPropertiesForKeys: nil
                ).first(where: { $0.lastPathComponent.hasPrefix("python3") }) {
                    let sitePackages = pythonDir.appendingPathComponent("site-packages").path
                    sys.path.insert(0, PythonObject(sitePackages))
                }
                break
            }
            searchDir = searchDir.deletingLastPathComponent()
        }

        // Add bundled Python modules path
        if let resourcePath = Bundle.main.resourcePath {
            let pythonPath = "\(resourcePath)/python"
            sys.path.insert(0, PythonObject(pythonPath))
        }

        // Add Resources/python relative to the source tree for development
        var sourceDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<5 {
            let candidate = sourceDir.appendingPathComponent("Sources/GroovyBox/Resources/python")
            if FileManager.default.fileExists(atPath: candidate.path) {
                sys.path.insert(0, PythonObject(candidate.path))
                break
            }
            sourceDir = sourceDir.deletingLastPathComponent()
        }

        guard let seq = try? Python.attemptImport("sequencer"),
              let numpy = try? Python.attemptImport("numpy") else {
            print("Failed to import sequencer or numpy")
            return
        }

        sequencer = seq
        np = numpy
        pythonReady = true
    }

    /// Render a one-shot hit sample for a single track.
    /// Returns mono [Float] audio. Called from background thread only.
    func renderHit(track: String, params: [String: Double], bassNote: String = "C2") -> [Float]? {
        onPythonThread { [self] in
            guard pythonReady, let sequencer = sequencer else { return nil }

            let pyPattern = sequencer.Pattern()

            // Set params for this track
            for (key, value) in params {
                pyPattern.params[PythonObject(track)][PythonObject(key)] = PythonObject(value)
            }

            // Activate step 0 at full velocity
            pyPattern.steps[PythonObject(track)][PythonObject(0)] = PythonObject(true)
            pyPattern.velocities[PythonObject(track)][PythonObject(0)] = PythonObject(1.0)

            // Set bass note if bass track
            if track == "bass" {
                pyPattern.bass_notes[PythonObject(0)] = PythonObject(bassNote)
            }

            // Render step 0 at 120 BPM (just to get the hit audio)
            let result = sequencer.render_step(
                pyPattern,
                step_index: PythonObject(0),
                bpm: PythonObject(120.0)
            )

            // Extract mono (left channel) from stereo result
            let flat = result.flatten()
            let count = Int(flat.shape[0])!
            let frameCount = count / 2
            var buffer = [Float](repeating: 0, count: frameCount)
            for i in 0..<frameCount {
                buffer[i] = Float(flat[PythonObject(i * 2)])!
            }

            // Trim trailing silence
            var lastNonZero = buffer.count - 1
            while lastNonZero > 0 && abs(buffer[lastNonZero]) < 0.0001 {
                lastNonZero -= 1
            }
            return Array(buffer.prefix(lastNonZero + 1))
        }
    }

}
