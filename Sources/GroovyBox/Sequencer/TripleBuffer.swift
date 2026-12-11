import GroovyDSP

/// Lock-free single-writer / single-reader hand-off of a whole value: three
/// pre-allocated slots and one C atomic word (`GDSPAtomic`, heap memory).
///
/// The word holds the middle slot's index (bits 0-1) plus a fresh bit
/// (bit 2). The writer owns the back slot, the reader the front slot. The
/// writer stores a value into its back slot and swaps it in as the middle
/// (`gdsp_atomic_exchange`, acq_rel), getting the old middle back as its
/// next back slot; the reader, when the fresh bit is set, swaps its front
/// slot in for the middle. Neither side ever waits, and the reader always
/// adopts the newest publish (intermediate ones are skipped, so a value
/// must be full state, never a delta).
///
/// Rules:
/// - One writer at a time (the UI thread): `publish`, `edit`, `latest`,
///   `adoptPending`, `reset`. The role may pass to another thread only with
///   a join or similar happens-before in between. DEBUG builds assert that
///   two writer calls never overlap.
/// - One reader (the audio thread): `acquire` and `current`. The reader
///   reads its slot in place through `current` and never writes it, so the
///   writer is the only thread that overwrites a slot, and old contents are
///   released on the writer's thread. `acquire` does not allocate, lock or
///   free.
/// - Protection window: no copy of `current.pointee`, nor of any array or
///   class reference taken from it, may live across the reader's next
///   `acquire()`, and no stored property may cache one.
/// - `adoptPending` and `reset` run the reader's adoption from the writer's
///   thread, so they are quiescent only: call them while no thread is
///   reading this buffer (before playback, in an export snapshot, in tests).
/// - Stale slots keep their contents until the writer next overwrites them
///   (at most two stale values per buffer).
final class TripleBuffer<Value> {
    private let slots: UnsafeMutablePointer<Value>
    /// Middle slot index (bits 0-1) | 4 when fresh. Heap memory.
    private let state: UnsafeMutablePointer<GDSPAtomic>
    /// Writer: the slot it writes next.
    private var back: Int32 = 2
    /// Writer: the slot of its last publish (or the initial front).
    private var latestIndex: Int32 = 0
    /// Reader: the slot it reads.
    private var front: Int32 = 0

    private static var freshBit: Int32 { 4 }

    #if DEBUG
    /// Writer-side publishes so far (tests).
    private(set) var publishCountForTesting = 0
    /// 1 while a writer-side call runs: two overlapping writers trip the
    /// assert (plan review 3). Heap memory.
    private let writerInProgress: UnsafeMutablePointer<GDSPAtomic>
    #endif

    /// All three slots hold `initial`; the reader starts on slot 0, the
    /// middle is slot 1, the writer's back slot is 2, nothing is fresh.
    init(_ initial: Value) {
        slots = .allocate(capacity: 3)
        slots.initialize(repeating: initial, count: 3)
        state = .allocate(capacity: 1)
        state.initialize(to: GDSPAtomic(v: 1))
        #if DEBUG
        writerInProgress = .allocate(capacity: 1)
        writerInProgress.initialize(to: GDSPAtomic(v: 0))
        #endif
    }

    deinit {
        slots.deinitialize(count: 3)
        slots.deallocate()
        state.deallocate()
        #if DEBUG
        writerInProgress.deallocate()
        #endif
    }

    // MARK: - Writer

    /// Publish `value`. The back slot's old contents are released here, on
    /// the writer's thread.
    func publish(_ value: Value) {
        writer { publishLocked(value) }
    }

    /// Publish `latest` changed by `body`, as one publish.
    func edit(_ body: (inout Value) -> Void) {
        writer {
            var v = slots[Int(latestIndex)]
            body(&v)
            publishLocked(v)
        }
    }

    /// The writer's last published value (or the initial value). Writer
    /// thread only: it reads the slot of the last publish, which only the
    /// writer writes, and only once a later publish has replaced it.
    var latest: Value { writer { slots[Int(latestIndex)] } }

    /// `body` on the writer's last published value in place, without
    /// copying it. Writer thread only, as `latest`; the pointer must not
    /// outlive `body`.
    func withLatest<R>(_ body: (UnsafePointer<Value>) -> R) -> R {
        writer { body(UnsafePointer(slots + Int(latestIndex))) }
    }

    // MARK: - Reader

    /// Adopt the newest publish if there is one not yet adopted. True when
    /// it did. Reader thread only; no allocation, lock or free.
    @discardableResult
    func acquire() -> Bool {
        guard gdsp_atomic_load(state) & Self.freshBit != 0 else { return false }
        front = gdsp_atomic_exchange(state, front) & 3
        return true
    }

    /// The reader's slot, read in place. Never written through by the
    /// reader. Reader thread only (or quiescent).
    var current: UnsafeMutablePointer<Value> { slots + Int(front) }

    // MARK: - Quiescent

    /// The reader's `acquire()`, run from the writer while no thread reads
    /// this buffer. True when it adopted a newer publish.
    @discardableResult
    func adoptPending() -> Bool {
        writer { acquire() }
    }

    /// Publish `value` and adopt it at once, while no thread reads this
    /// buffer.
    func reset(_ value: Value) {
        writer {
            publishLocked(value)
            _ = acquire()
        }
    }

    // MARK: - Private

    private func publishLocked(_ value: Value) {
        slots[Int(back)] = value
        let old = gdsp_atomic_exchange(state, back | Self.freshBit)
        latestIndex = back
        back = old & 3
        #if DEBUG
        publishCountForTesting += 1
        #endif
    }

    /// Runs a writer-side call; in DEBUG asserts that no other writer-side
    /// call is in progress.
    @inline(__always)
    private func writer<R>(_ body: () -> R) -> R {
        #if DEBUG
        let was = gdsp_atomic_exchange(writerInProgress, 1)
        assert(was == 0, "TripleBuffer: two writers overlap")
        defer { gdsp_atomic_store(writerInProgress, 0) }
        #endif
        return body()
    }
}

/// Sendable only for a Sendable `Value`: the buffer moves values from the
/// writer's thread to the reader's. Its own state is shared lock-free under
/// the single-writer / single-reader rule above, hence unchecked.
extension TripleBuffer: @unchecked Sendable where Value: Sendable {}
