import Foundation

/// The per-track stereo accumulators of the render callback (FX to C++
/// item 3, ruling 8): one allocation of `2 * tracks * capacity` floats,
/// zeroed at init, with C pointer tables to every lane, so one C call
/// (`gdsp_fx_process_tracks`) reaches all of them without bridging Swift
/// arrays. Pointers are stable for the object's life. Held as a `let` by
/// the engine and by each offline render.
///
/// Threading: built and freed off the audio thread; the render thread
/// only reads and writes the samples through the pointers.
final class TrackBuffers: @unchecked Sendable {
    let tracks: Int
    let capacity: Int

    /// Left lanes at `t * capacity`, right lanes at `(tracks + t) * capacity`.
    private let storage: UnsafeMutablePointer<Float>
    private let storageCount: Int
    private let leftPointers: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>
    private let rightPointers: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>

    /// `tracks` lanes of `capacity` frames each (negative values count as 0).
    init(tracks: Int, capacity: Int) {
        self.tracks = max(0, tracks)
        self.capacity = max(0, capacity)
        storageCount = 2 * self.tracks * self.capacity
        storage = UnsafeMutablePointer<Float>.allocate(capacity: max(1, storageCount))
        storage.initialize(repeating: 0, count: max(1, storageCount))
        leftPointers = .allocate(capacity: max(1, self.tracks))
        rightPointers = .allocate(capacity: max(1, self.tracks))
        leftPointers.initialize(repeating: nil, count: max(1, self.tracks))
        rightPointers.initialize(repeating: nil, count: max(1, self.tracks))
        for t in 0..<self.tracks {
            leftPointers[t] = storage + t * self.capacity
            rightPointers[t] = storage + (self.tracks + t) * self.capacity
        }
    }

    deinit {
        storage.deinitialize(count: max(1, storageCount))
        storage.deallocate()
        leftPointers.deinitialize(count: max(1, tracks))
        rightPointers.deinitialize(count: max(1, tracks))
        leftPointers.deallocate()
        rightPointers.deallocate()
    }

    /// Track `t`'s left lane (`capacity` frames). `t` must be in range.
    @inline(__always)
    func left(_ t: Int) -> UnsafeMutableBufferPointer<Float> {
        precondition(t >= 0 && t < tracks, "TrackBuffers: track out of range")
        return UnsafeMutableBufferPointer(start: storage + t * capacity, count: capacity)
    }

    /// Track `t`'s right lane (`capacity` frames). `t` must be in range.
    @inline(__always)
    func right(_ t: Int) -> UnsafeMutableBufferPointer<Float> {
        precondition(t >= 0 && t < tracks, "TrackBuffers: track out of range")
        return UnsafeMutableBufferPointer(start: storage + (tracks + t) * capacity, count: capacity)
    }

    /// The C pointer tables (`tracks` entries each): `leftTable[t]` is
    /// `left(t).baseAddress`.
    var leftTable: UnsafePointer<UnsafeMutablePointer<Float>?> { UnsafePointer(leftPointers) }
    var rightTable: UnsafePointer<UnsafeMutablePointer<Float>?> { UnsafePointer(rightPointers) }

    /// Tests: track `t`'s first `frames` samples as arrays (allocates).
    func copy(track t: Int, frames: Int) -> (l: [Float], r: [Float]) {
        let n = max(0, min(frames, capacity))
        return (Array(left(t).prefix(n)), Array(right(t).prefix(n)))
    }
}
