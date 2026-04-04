import Foundation

protocol RhythmGenerator {
    var name: String { get }
    var stepCount: Int { get }
    func generate() -> [Bool]
}

enum RhythmMode: Equatable {
    case manual

    var name: String {
        switch self {
        case .manual: return "Manual"
        }
    }

    func generate() -> [Bool] {
        switch self {
        case .manual: return []
        }
    }

    static func == (lhs: RhythmMode, rhs: RhythmMode) -> Bool {
        switch (lhs, rhs) {
        case (.manual, .manual): return true
        }
    }
}
