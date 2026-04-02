import Foundation
import PythonKit

@Observable
final class AudioBridge: @unchecked Sendable {
    private var sequencer: PythonObject?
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
    private func onPythonThread<T>(_ work: @escaping () -> T) -> T {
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

    // MARK: - Pattern Rendering

    func renderPattern(_ pattern: Pattern) -> [Float]? {
        onPythonThread { [self] in
            guard pythonReady, let sequencer = sequencer else { return nil }

            let pyPattern = buildPyPattern(pattern, sequencer: sequencer)

            var trackGains = PythonObject([:] as [String: Double])
            for track in Const.tracks {
                trackGains[PythonObject(track)] = PythonObject(pattern.gains[track] ?? 1.0)
            }

            let result = sequencer.render_pattern(
                pyPattern,
                bpm: PythonObject(pattern.bpm),
                track_gains: trackGains
            )

            let flat = result.flatten()
            let count = Int(flat.shape[0])!
            var buffer = [Float](repeating: 0, count: count)
            for i in 0..<count {
                buffer[i] = Float(flat[PythonObject(i)])!
            }
            return buffer
        }
    }

    /// Render a single step to stereo [Float]. Used for per-step playback.
    func renderStep(_ pattern: Pattern, step: Int) -> [Float]? {
        onPythonThread { [self] in
            guard pythonReady, let sequencer = sequencer else { return nil }

            let pyPattern = buildPyPattern(pattern, sequencer: sequencer)

            let result = sequencer.render_step(
                pyPattern,
                step_index: PythonObject(step),
                bpm: PythonObject(pattern.bpm)
            )

            let flat = result.flatten()
            let count = Int(flat.shape[0])!
            var buffer = [Float](repeating: 0, count: count)
            for i in 0..<count {
                buffer[i] = Float(flat[PythonObject(i)])!
            }
            return buffer
        }
    }

    /// Get the number of audio samples in one step.
    func stepSamples(bpm: Double) -> Int {
        onPythonThread { [self] in
            guard let sequencer = sequencer else { return 0 }
            return Int(sequencer.step_samples(bpm: PythonObject(bpm)))!
        }
    }

    /// Build a PythonObject Pattern from the Swift Pattern.
    private func buildPyPattern(_ pattern: Pattern, sequencer: PythonObject) -> PythonObject {
        let pyPattern = sequencer.Pattern()

        for track in Const.tracks {
            guard let steps = pattern.steps[track] else { continue }
            for (i, active) in steps.enumerated() {
                pyPattern.steps[PythonObject(track)][PythonObject(i)] = PythonObject(active)
            }
        }
        for track in Const.tracks {
            guard let vels = pattern.velocities[track] else { continue }
            for (i, vel) in vels.enumerated() {
                pyPattern.velocities[PythonObject(track)][PythonObject(i)] = PythonObject(vel)
            }
        }
        for (i, note) in pattern.bassNotes.enumerated() {
            pyPattern.bass_notes[PythonObject(i)] = PythonObject(note)
        }
        for track in Const.tracks {
            guard let params = pattern.params[track] else { continue }
            for (key, value) in params {
                pyPattern.params[PythonObject(track)][PythonObject(key)] = PythonObject(value)
            }
        }

        return pyPattern
    }

    // MARK: - Pattern Randomization

    /// Load default synth params and param ranges from Python.
    func loadDefaults(_ pattern: Pattern) {
        onPythonThread { [self] in
            guard pythonReady, let sequencer = sequencer else { return }

            let pyPattern = sequencer.Pattern()

            // Copy default params
            let paramDict = pyPattern.params
            for track in Const.tracks {
                let trackParams = paramDict[PythonObject(track)]
                var swiftParams: [String: Double] = [:]
                for key in trackParams.keys() {
                    let k = String(key)!
                    swiftParams[k] = Double(trackParams[key])!
                }
                pattern.params[track] = swiftParams
            }

            // Copy param ranges
            let ranges = sequencer.PARAM_RANGES
            for track in Const.tracks {
                let trackRanges = ranges[PythonObject(track)]
                var swiftRanges: [String: ClosedRange<Double>] = [:]
                for key in trackRanges.keys() {
                    let k = String(key)!
                    let tuple = trackRanges[key]
                    let lo = Double(tuple[0])!
                    let hi = Double(tuple[1])!
                    swiftRanges[k] = lo...hi
                }
                pattern.paramRanges[track] = swiftRanges
            }
        }
    }

    func randomize(_ pattern: Pattern) {
        onPythonThread { [self] in
            guard pythonReady, let sequencer = sequencer else { return }

            let pyPattern = sequencer.Pattern()
            pyPattern.randomize(
                style: PythonObject("random"),
                groove: PythonObject(pattern.groove)
            )

            for track in Const.tracks {
                for i in 0..<Const.steps {
                    pattern.steps[track]?[i] = Bool(pyPattern.steps[PythonObject(track)][PythonObject(i)])!
                    pattern.velocities[track]?[i] = Double(pyPattern.velocities[PythonObject(track)][PythonObject(i)])!
                }
            }
            for i in 0..<Const.steps {
                pattern.bassNotes[i] = String(pyPattern.bass_notes[PythonObject(i)])!
            }

            let paramDict = pyPattern.params
            for track in Const.tracks {
                let trackParams = paramDict[PythonObject(track)]
                var swiftParams: [String: Double] = [:]
                for key in trackParams.keys() {
                    let k = String(key)!
                    swiftParams[k] = Double(trackParams[key])!
                }
                pattern.params[track] = swiftParams
            }
        }
    }

    // MARK: - Utilities

    func barSamples(bpm: Double) -> Int {
        onPythonThread { [self] in
            guard let sequencer = sequencer else { return 0 }
            return Int(sequencer.bar_samples(bpm: PythonObject(bpm)))!
        }
    }
}
