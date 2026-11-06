import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// The lock-free single-writer / single-reader hand-off every UI-to-audio
/// value travels through (`docs/plans/2026-11-03-audio-thread-safety-plan.md`,
/// Task 2).
@Suite("Triple buffer")
struct TripleBufferTests {

    // MARK: - Helpers

    /// A result slot a test thread writes and the test reads after a join.
    final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// Runs `body` on a new thread and returns once it has finished.
    static func onThread(_ body: @escaping @Sendable () -> Void) -> DispatchSemaphore {
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            body()
            done.signal()
        }
        thread.stackSize = 1 << 20
        thread.start()
        return done
    }

    static func threadID() -> UInt { UInt(bitPattern: pthread_self()) }

    // MARK: - Single thread

    @Test("the newest publish wins, and is adopted once")
    func newestWins() {
        let tb = TripleBuffer(0)
        tb.publish(1); tb.publish(2); tb.publish(3)
        #expect(tb.acquire())
        #expect(tb.current.pointee == 3)
        #expect(!tb.acquire())
        #expect(tb.current.pointee == 3)
    }

    @Test("the reader keeps its slot until it acquires")
    func readerKeepsSlotUntilAcquire() {
        let tb = TripleBuffer(0)
        tb.publish(1)
        #expect(tb.acquire())
        tb.publish(2)
        #expect(tb.current.pointee == 1)
        tb.publish(3)
        #expect(tb.current.pointee == 1)
        #expect(tb.acquire())
        #expect(tb.current.pointee == 3)
    }

    @Test("latest is the writer's view, before any acquire")
    func latestIsWriterView() {
        let tb = TripleBuffer(0)
        #expect(tb.latest == 0)
        #expect(tb.current.pointee == 0)
        tb.publish(1); tb.publish(2); tb.publish(3)
        #expect(tb.latest == 3)
        #expect(tb.current.pointee == 0)
    }

    @Test("edit publishes the modified latest value once")
    func editPublishesOnce() {
        let tb = TripleBuffer([1, 2])
        tb.publish([1, 2, 3])
        #if DEBUG
        let before = tb.publishCountForTesting
        #endif
        tb.edit { $0.append(4); $0[0] = 9 }
        #if DEBUG
        #expect(tb.publishCountForTesting == before + 1)
        #endif
        #expect(tb.latest == [9, 2, 3, 4])
        #expect(tb.acquire())
        #expect(tb.current.pointee == [9, 2, 3, 4])
    }

    @Test("adoptPending and reset adopt without a reader")
    func quiescentAdoption() {
        let tb = TripleBuffer(0)
        tb.publish(5)
        tb.adoptPending()
        #expect(tb.current.pointee == 5)
        #expect(!tb.acquire())
        tb.reset(7)
        #expect(tb.current.pointee == 7)
        #expect(tb.latest == 7)
        #expect(!tb.acquire())
    }

    @Test("gdsp_atomic_exchange returns the previous value")
    func exchangeReturnsPrevious() {
        let a = UnsafeMutablePointer<GDSPAtomic>.allocate(capacity: 1)
        defer { a.deallocate() }
        a.initialize(to: GDSPAtomic(v: 0))
        gdsp_atomic_store(a, 5)
        #expect(gdsp_atomic_exchange(a, 7) == 5)
        #expect(gdsp_atomic_load(a) == 7)
    }

    // MARK: - Concurrency

    struct Triple {
        var n: Int
        var m: Int
        var arr: [Int]
        init(_ n: Int) { self.n = n; m = n &* 31; arr = [n, n] }
        var consistent: Bool { m == n &* 31 && arr.count == 2 && arr[0] == n && arr[1] == n }
    }

    @Test("a concurrent reader never sees a torn value, and the last value arrives")
    func concurrentNoTornValue() {
        let count = 200_000
        let tb = TripleBuffer(Triple(-1))
        let writerDone = Box(false)
        let lock = NSLock()
        let result = Box((torn: 0, backwards: 0, last: -1, reads: 0))
        let reader = Self.onThread {
            var torn = 0, backwards = 0, last = -1, reads = 0
            while true {
                // Read the flag first: once it is set, the final publish has
                // happened, so the acquire below adopts it if still fresh.
                lock.lock(); let finished = writerDone.value; lock.unlock()
                if tb.acquire() {
                    let v = tb.current
                    if !v.pointee.consistent { torn += 1 }
                    if v.pointee.n < last { backwards += 1 }
                    last = v.pointee.n
                    reads += 1
                }
                if finished { break }
            }
            result.value = (torn, backwards, last, reads)
        }
        let writer = Self.onThread {
            for n in 0..<count { tb.publish(Triple(n)) }
            lock.lock(); writerDone.value = true; lock.unlock()
        }
        writer.wait()
        reader.wait()
        #expect(result.value.torn == 0)
        #expect(result.value.backwards == 0)
        #expect(result.value.last == count - 1)
        #expect(result.value.reads > 0)
    }

    final class Tracker: Sendable {
        let recorder: Recorder
        init(_ recorder: Recorder) { self.recorder = recorder }
        deinit { recorder.record(TripleBufferTests.threadID()) }
    }

    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var threads: [UInt] = []
        func record(_ t: UInt) { lock.lock(); threads.append(t); lock.unlock() }
        var all: [UInt] { lock.lock(); defer { lock.unlock() }; return threads }
    }

    struct Tracked {
        var id: Int
        var tracker: Tracker
    }

    @Test("old slot contents are released on the writer thread")
    func oldContentsFreedOnWriterThread() {
        let recorder = Recorder()
        let tb = TripleBuffer(Tracked(id: -1, tracker: Tracker(recorder)))
        // Keep the buffer alive until the checks: its deinit (on this
        // thread) releases the three slots, which must not count.
        withExtendedLifetime(tb) {
            let stop = Box(false)
            let lock = NSLock()
            let writerThread = Box<UInt>(0)
            let reads = Box(0)
            let reader = Self.onThread {
                var n = 0
                while true {
                    lock.lock(); let s = stop.value; lock.unlock()
                    if s { break }
                    if tb.acquire() { n &+= tb.current.pointee.id >= -1 ? 1 : 0 }
                }
                reads.value = n
            }
            let writer = Self.onThread {
                writerThread.value = Self.threadID()
                for i in 0..<20_000 { tb.publish(Tracked(id: i, tracker: Tracker(recorder))) }
            }
            writer.wait()
            lock.lock(); stop.value = true; lock.unlock()
            reader.wait()
            let recorded = recorder.all
            #expect(recorded.count >= 20_000 - 2, "every overwritten value is released")
            #expect(recorded.allSatisfy { $0 == writerThread.value },
                    "\(recorded.filter { $0 != writerThread.value }.count) releases off the writer thread")
            #expect(reads.value > 0)
        }
    }

    /// The writer role may pass from one thread to another with a join in
    /// between (as `editBurstNotLost` does); the DEBUG overlap check must
    /// not fire. The check firing on a real overlap is covered by review,
    /// since a failed assert would end the test process.
    @Test("writers may hand over sequentially")
    func writersHandOverSequentially() {
        let tb = TripleBuffer(0)
        Self.onThread { for i in 0..<1_000 { tb.publish(i) } }.wait()
        Self.onThread {
            for i in 1_000..<2_000 { tb.publish(i) }
            tb.edit { $0 += 1 }
        }.wait()
        #expect(tb.latest == 2_000)
        #expect(tb.acquire())
        #expect(tb.current.pointee == 2_000)
    }

    @Test("acquire and in-place reads do not allocate while the writer publishes")
    func readerOpsAllocationFree() {
        let tb = TripleBuffer([Int](repeating: 0, count: 64))
        let stop = Box(false)
        let lock = NSLock()
        let counted = Box<Int64>(-1)
        let sum = Box(0)
        let writer = Self.onThread {
            var i = 0
            while true {
                lock.lock(); let s = stop.value; lock.unlock()
                if s { break }
                tb.publish([Int](repeating: i, count: 64))
                i &+= 1
            }
        }
        Self.onThread {
            var s = 0
            gdsp_malloc_counter_begin()
            for _ in 0..<10_000 {
                tb.acquire()
                let v = tb.current
                s &+= v.pointee[0] &+ v.pointee.count
            }
            counted.value = gdsp_malloc_counter_end()
            sum.value = s
        }.wait()
        lock.lock(); stop.value = true; lock.unlock()
        writer.wait()
        #expect(counted.value == 0, "the reader allocated \(counted.value) times")
        #expect(sum.value != 0)
    }
}
