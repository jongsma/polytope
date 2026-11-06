import Foundation
import os

/// Progress and cancel for one background export, shared between the
/// render (any thread, never the audio thread) and the UI.
///
/// The render calls `report(rendered:of:)` once per block and checks
/// `isCancelled` before each block; the UI polls `fraction` and may call
/// `cancel()`. `beginWriting()` is the single commit point between render
/// and write: it fails if cancel came first, and once it has succeeded
/// `cancel()` is ignored, so an export ends either cancelled with no file
/// or written in full.
///
/// State sits behind an `OSAllocatedUnfairLock` (`Atomic` needs macOS 15).
final class ExportProgress: @unchecked Sendable {
    private struct State {
        var fraction: Double = 0
        var cancelled = false
        var writing = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let onReport: (@Sendable (Double) -> Void)?

    /// `onReport` is called synchronously on the reporting thread with the
    /// new fraction, after every `report(rendered:of:)`, outside the lock.
    init(onReport: (@Sendable (Double) -> Void)? = nil) {
        self.onReport = onReport
    }

    /// Render progress, 0...1; never decreases.
    var fraction: Double { state.withLock { $0.fraction } }

    /// Store `rendered / total` (clamped to 0...1) if it is above the
    /// current fraction, then call `onReport` with the fraction.
    func report(rendered: Int, of total: Int) {
        let new = total > 0 ? min(1, max(0, Double(rendered) / Double(total))) : 1
        let f = state.withLock { s -> Double in
            s.fraction = max(s.fraction, new)
            return s.fraction
        }
        onReport?(f)
    }

    /// Ask the render to stop. Returns false, and changes nothing, once
    /// `beginWriting()` has succeeded.
    @discardableResult
    func cancel() -> Bool {
        state.withLock { s in
            if s.writing { return false }
            s.cancelled = true
            return true
        }
    }

    var isCancelled: Bool { state.withLock { $0.cancelled } }

    /// Commit to writing the files. False if the export was cancelled first.
    func beginWriting() -> Bool {
        state.withLock { s in
            if s.cancelled { return false }
            s.writing = true
            return true
        }
    }

    var isWriting: Bool { state.withLock { $0.writing } }
}
