import Foundation

/// Lock-free per-track peak level storage.
///
/// Layout: [kick, snare, hihat, openhat, clap, bass, masterL, masterR].
/// Writes happen from the audio thread; reads happen from the main thread.
/// Aligned-`Float` stores on ARM64 / x86_64 are naturally atomic, so
/// `writePeak` is lock-free and allocation-free -- safe for the render
/// callback per `CLAUDE.md`'s audio-thread discipline.
final class MeterState: @unchecked Sendable {
    static let kickIndex = 0
    static let snareIndex = 1
    static let hihatIndex = 2
    static let openhatIndex = 3
    static let clapIndex = 4
    static let bassIndex = 5
    static let masterLeftIndex = 6
    static let masterRightIndex = 7

    let count: Int = 8

    private let storage: UnsafeMutablePointer<Float>

    init() {
        storage = UnsafeMutablePointer<Float>.allocate(capacity: 8)
        storage.initialize(repeating: 0, count: 8)
    }

    deinit {
        storage.deinitialize(count: count)
        storage.deallocate()
    }

    /// Audio-thread write. Single aligned `Float` store -- atomic, no alloc.
    @inline(__always)
    func writePeak(index: Int, value: Float) {
        storage[index] = value
    }

    /// Main-thread read. May briefly see a stale value; acceptable for meters.
    @inline(__always)
    func readPeak(index: Int) -> Float {
        storage[index]
    }

    /// Zero every slot. Called on playback stop so meters drop to silence
    /// within one UI tick rather than decaying over seconds.
    func resetAll() {
        for i in 0..<count {
            storage[i] = 0
        }
    }
}
