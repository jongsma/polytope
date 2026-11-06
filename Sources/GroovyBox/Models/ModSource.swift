import Foundation

/// A modulation source: one of the four LFOs or one of the four trigger
/// envelopes (plan ruling 17). Assign mode, the routing window's
/// selection and the Option-drag amount edit all name a source this way.
enum ModSource: Hashable, Sendable {
    case lfo(Int)
    case env(Int)

    /// "LFO 1" ... "ENV 4" (user-facing, 1-based).
    var title: String {
        switch self {
        case .lfo(let i): return "LFO \(i + 1)"
        case .env(let i): return "ENV \(i + 1)"
        }
    }

    /// The source's index within its own bank (0...3).
    var index: Int {
        switch self {
        case .lfo(let i), .env(let i): return i
        }
    }

    /// LFO 1-4, then ENV 1-4: the routing window's sidebar order and the
    /// Option-drag search order.
    static let all: [ModSource] = (0..<4).map { .lfo($0) } + (0..<4).map { .env($0) }
}
