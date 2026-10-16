@testable import GroovyBox

/// Every engine with a streamed registry entry: the registered engines plus
/// the hidden CAPCOM easter-egg engine, which is not in `SynthEngines.all`
/// (post-B5 cleanup ruling 1). Delegates to the production lookup.
enum TestEngines {
    static let all: [any SynthEngine] = SynthEngines.all + SynthEngines.hidden

    static func named(_ name: String) -> (any SynthEngine)? {
        SynthEngines.named(name)
    }
}
