import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// Post-migration clean-up B, quirk 2 (plan
/// docs/plans/2026-12-13-post-migration-cleanup-b-plan.md, rulings 7, 8 and
/// 10): the FX sites that depended on Darwin's libm rewrites (sin and cos
/// of one value fused into `__sincosf_stret`, `pow(2, x)` rewritten to
/// `exp2f`) and the master stages' per-sample `tanhf` call portable
/// functions instead (`PortableMath.h`, `PortableTanh.h`): no libm, every
/// constant a bit pattern, the same bits on every IEEE-754 platform.
///
/// This suite pins the sites (a source pin over every non-voice file of
/// `Sources/GroovyDSP`, widened by the portable libm follow-up: no libm
/// call but the pending ones each site task removes) and the float
/// functions through their ten C pins (`gdsp_portable_sin`,
/// `gdsp_portable_cos`, `gdsp_portable_exp2`, `gdsp_portable_exp_wide`,
/// `gdsp_portable_exp10`, `gdsp_portable_log10`, `gdsp_portable_sin_scalar`,
/// `gdsp_portable_tanh_scalar`, and since the portable libm follow-up's
/// Task 2 `gdsp_portable_pow`, `gdsp_portable_log`): golden bit patterns
/// (the cross-platform pin), accuracy against double libm and the special
/// values. The double forms are in `PortableMathDoubleTests`.
@Suite("Portable sin, cos, exp2, exp, 10^x, log10, pow and log")
struct PortableMathTests {

    // MARK: source pin

    // Portable libm follow-up (plan
    // docs/plans/2026-12-15-portable-libm-followup-plan.md, Task 1, rulings
    // 1-3 and 14): the pin reads every file of `Sources/GroovyDSP` that is
    // not an engine voice (and the C header), so a new file is pinned by
    // default. The libm calls still in those files are listed as pending
    // entries, each owned by the task that removes it; the pin fails when a
    // file's count differs from its pending count in either direction, so
    // a site task proves its sites gone by lowering its counts. Final
    // exemptions are by exact text, expected count and reason.

    /// Ruling 1: the engine voices, kept bit identical to the Swift
    /// reference engines (which run on Darwin libm), and the files that host
    /// them. The pin does not read these; every other `.cpp` / `.h` in
    /// `Sources/GroovyDSP` is pinned.
    static let voiceFiles: [String] = [
        "DSPCore.h", "Voices.cpp", "Voices.h", "Engines.cpp", "EngineTable.cpp", "EngineTable.h",
        "VoicePool.cpp", "VoicePool.h",
    ] + [
        "DualOscNoise", "FM", "KarplusStrong", "LayeredTransient", "MetallicPartials", "Modal", "PhaseDist",
        "PitchSweepDrum", "Pulsar", "Quindar", "Scanned", "Stochastic", "Vosim", "Waveguide",
    ].flatMap { ["\($0).cpp", "\($0).h"] }

    static var dspDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/GroovyDSP")
    }

    /// The entries of `Sources/GroovyDSP`, or nil if the directory cannot
    /// be listed (review M1: `sourcePinCoversEveryNonVoiceFile` then fails,
    /// instead of every parametrised pin running zero cases).
    static let dspListing: [String]? = try? FileManager.default.contentsOfDirectory(atPath: dspDirectory.path)

    /// Every `.cpp` / `.h` in `Sources/GroovyDSP` that is not a voice file
    /// (read from the directory), plus the C header. The only subdirectory
    /// is `include` (checked by `sourcePinCoversEveryNonVoiceFile`).
    static let pinnedFiles: [String] = {
        let names = dspListing ?? []
        return names.filter { ($0.hasSuffix(".cpp") || $0.hasSuffix(".h")) && !voiceFiles.contains($0) }.sorted()
            + ["include/GroovyDSP.h"]
    }()

    /// Ruling 14: every libm function whose result can differ between
    /// IEEE-754 platforms (and `fma`, exact but a fusion `-ffp-contract=off`
    /// keeps apart). The IEEE-exact ones (`sqrt`, `floor`, `ceil`, `fabs`,
    /// `fmin`, `fmax`, `round`, `trunc`, `fmod`, `copysign`, `lround`,
    /// `lrint`, `nearbyint`) are allowed.
    static let libmNames = [
        "tanh", "sinh", "cosh", "sin", "cos", "tan", "sincos", "exp", "exp2", "expm1", "exp10", "log", "log10",
        "log2", "log1p", "pow", "atan", "atan2", "asin", "acos", "asinh", "acosh", "atanh", "cbrt", "hypot", "erf",
        "erfc", "fma", "lgamma", "tgamma", "remainder", "remquo",
    ]
    /// Other routes to platform math, banned outright in pinned files
    /// (review M-c): `<complex>` (its functions call libm), Accelerate and
    /// its vDSP / vForce routines (CLAUDE.md: Apple vector routines cannot
    /// be reproduced in portable C++). ICU patterns, counted on the
    /// stripped text; each must be 0.
    static let bannedSpellings: [(name: String, pattern: String)] = [
        ("<complex>", "#\\s*include\\s*<\\s*complex(?:\\.h)?\\s*>"),
        ("std::complex", "(?<!\(identifierChar))complex\\s*<"),
        ("_Complex", "(?<!\(identifierChar))_Complex(?!\(identifierChar))"),
        ("Accelerate", "(?<!\(identifierChar))Accelerate(?!\(identifierChar))"),
        ("vDSP_", "(?<!\(identifierChar))vDSP_"),
        ("vForce vv*", "(?<!\(identifierChar))vv[a-z][a-z0-9]*\\s*\\("),
    ]
    /// Darwin's internal entry points (the rewrites' targets): never spelled.
    static let darwinInternals = ["__sincosf_stret", "__sincos_stret", "__exp10f", "__exp10"]

    /// The voice headers a pinned file can include; every top-level name
    /// they define is either a voice helper or an FX-safe helper (review:
    /// the helper sets are checked against the tree).
    static let voiceHeaders = ["DSPCore.h", "EngineTable.h", "Voices.h", "VoicePool.h"]

    /// Ruling 2: voice-header helpers with libm (in their own definition,
    /// or, for `OutputStage`, through the helpers it holds) that only the
    /// voices may use. Each is counted as a whole-word token; `saturate` and
    /// `modulated` only qualified (`gdsp::saturate`, whitespace allowed
    /// around `::`), because `DelayBBD.cpp` and `TrackFX.cpp` define their
    /// own and `modulated` is also a field name. `tunedHz` (`EngineTable.h`)
    /// was found by the tree check. `tanhXdX`, the one FX use of a voice
    /// helper, left `DSPCore.h` in Task 10 (`PortableMathD.h`'s
    /// `portableTanhXdX`), so a use of it no longer compiles.
    static let voiceHelpers = [
        "DecayEnv", "velocityGain", "expEnvAt", "saturateAsym", "Biquad", "HighpassD", "ExactDecay", "OutputStage",
        "tunedHz", "gdsp::saturate", "gdsp::modulated",
    ]

    /// The helper name a `voiceHelpers` entry stands for.
    static func helperName(_ helper: String) -> String {
        helper.components(separatedBy: "::").last ?? helper
    }

    /// Ruling 2: the unqualified `saturate(` / `modulated(` per pinned file,
    /// recorded from the tree (each the file's own helper: `DelayBBD.cpp`'s
    /// `saturate`, `TrackFX`'s `modulated`). A new unqualified call fails
    /// and is checked by hand: it may be `DSPCore.h`'s voice helper.
    static let expectedLocalHelperCalls: [String: [String: Int]] = [
        "DelayBBD.cpp": ["saturate": 2],
        "TrackFX.cpp": ["modulated": 9],
        "TrackFX.h": ["modulated": 1],
    ]

    /// Ruling 2: every other top-level name of the voice headers, which FX
    /// code may use: each definition is libm-free. Used by pinned files
    /// today: `Halfband2x`, `resLawProminenceDb`, `clampRate`, `swiftMin`,
    /// `swiftMax`, `swiftInt`, `kSwiftPi`, `peakInto`, `Rng` (Filter's
    /// dither) and `GDSPHandle` (the C handle).
    static let fxUsedCoreHelpers = [
        // DSPCore.h
        "Rng", "kMaxSampleRate", "kMaxFXSampleRate", "SlotInfo", "kSwiftPi", "streamRng", "Pink", "pinkPeak",
        "Smoother", "CutFade", "VoiceInit", "waveFold", "Halfband2x", "clampDisc", "AttackRamp", "resLawProminenceDb",
        "swiftMin", "swiftMax", "swiftInt", "clampRate", "peakInto",
        // EngineTable.h
        "EngineInfo", "kFallbackNoteHz", "kFallbackNoteIndex", "sanitizeNoteHz", "bankSeed", "engineInfo", "hitLength",
        "sanitizeParams",
        // Voices.h
        "VoiceSet", "voiceTrigger", "voiceRender", "voicePreSaturation", "voicePrepare",
        // VoicePool.h
        "VoiceSlot", "TrackSlot", "GDSPHandle",
    ]

    /// A libm call (or voice-helper use) still in a pinned file, owned by
    /// the plan task that removes it. One file and function may carry
    /// several entries (one per task); the pin sums them.
    struct Pending: Sendable {
        var file: String
        var function: String
        var count: Int
        var task: Int
    }

    /// The plan's inventory on `81fb72a` (105 libm calls and the two
    /// `tanhXdX` uses). Each site task lowers its own entries to zero.
    static let pendingSites: [Pending] = [
        // Task 4: reverb per-block sites (13): done (Spring's makeup
        // numerator is a portable literal, the rest portable calls).
        // Task 5: delay and Valve per-block sites (14): done (portable
        // calls; Valve's pow included).
        // Task 6: track FX knob table and trigger envelopes (11): done
        // (portable calls; the envelopes' log(0.001) is a portable literal).
        // Task 7: reverb and delay per-sample sites (11): done (portable
        // scalar and batched tanh and sin; Granular's window cos and, since
        // R-10, Plate's MOD sin are final exemptions, below).
        // Task 8: Pitch-Shift (10): done (portable scalar tanh, exp, and
        // the double exp2, sin and cos).
        // Task 9: filter per-block, event and constant sites (36): done
        // (portable calls; eight fixed-argument calls are portable literals).
        // Task 10: filter per-sample sites (10) and the two tanhXdX uses:
        // done (portable calls; tanhXdX is PortableMathD.h's
        // portableTanhXdX), but for two bench exemptions below (the FREQ
        // ramp's tan and exp, the ladder's input pivot).
    ]

    /// The sum of the pending entries left for `file` and `function`.
    static func pending(_ file: String, _ function: String, in list: [Pending] = pendingSites) -> Int {
        list.filter { $0.file == file && $0.function == function }.reduce(0) { $0 + $1.count }
    }

    /// A final exemption: the exact text, removed before the file is
    /// searched, found exactly `count` times.
    struct Exemption: Sendable {
        var text: String
        var count: Int
        var reason: String
    }

    static let exemptions: [String: [Exemption]] = [
        "GroovyDSP.cpp": [
            Exemption(text: "gdsp::velocityGain(velocity)", count: 1,
                      reason: "voice helper: test seam of the voices' velocity curve"),
        ],
        // Portable libm follow-up Task 7, plan ruling 9: the bench screen
        // kept the grain window on libm (final exemption, ruling 3).
        "ReverbGranular.cpp": [
            Exemption(text: "std::cos(2 * kSwiftPi * phase)", count: 1,
                      reason: "bench (ruling 9): the grain window's per-sample cos, one per active grain; "
                          + "portableCos cost +6.0 % on Waveguide Granular sends, the branched scalar form "
                          + "(the one attempt, (b)) still +4.0 % over 81fb72a (release, A/P/B x 3)"),
        ],
        // Portable libm follow-up R-10, plan ruling 9: the bench gate kept
        // Plate's MOD LFO sin on libm (final exemption, ruling 3).
        "ReverbPlate.cpp": [
            Exemption(text: "std::sin(2 * kSwiftPi * u.modPhase)", count: 1,
                      reason: "bench (ruling 9, R-10): the MOD LFO's per-sample sin, one per frame per unit; "
                          + "portableSinScalar ((b), Task 7) cost +1.7 % (Waveguide Plate sends +2.2 % over "
                          + "81fb72a), the 64-frame vectorised portableSin batch (the one attempt, (a)) "
                          + "+2.8 % over 81fb72a (release, aligned, A/B/C x 3)"),
        ],
        // Portable libm follow-up Task 10, plan ruling 9: the FREQ ramp's
        // prewarp and the ladder's input pivot stay on libm (final
        // exemptions, ruling 3).
        "Filter.cpp": [
            Exemption(text: "std::tan(piOverOs * std::exp(double(c.logHz)))", count: 1,
                      reason: "bench (ruling 9): the prewarp g of every frame while FREQ ramps (every LFO or "
                          + "envelope on FREQ); portableTanD(piOverOs * portableExpD(...)) batched over a "
                          + "32-frame chunk in a branch-free vectorised loop (the one attempt, (a)) left "
                          + "five filter cases +2.5 to +2.9 % over 81fb72a (Waveguide envelopes +2.6 %, "
                          + "screams switching +2.9 %; release, A/P/B x 3); on libm all 13 are within +1.1 %"),
        ],
        "Ladder.h": [
            Exemption(text: "std::tanh(x) / x", count: 1,
                      reason: "bench (ruling 9): tanh(x) / x of the ladder's input pair, once per 2x tick on its "
                          + "recursive solve; portableTanhXdX (the one attempt, (c): Estrin's arrangement) "
                          + "cost +1.7 to +5.0 % over this libm form on the Waveguide ladder cases (all "
                          + "ladders top +5.0 %; release, B / C x 3)"),
        ],
    ]

    /// `text` without its comments and the contents of its string and
    /// character literals, in one left-to-right scan (review): `//` to the
    /// end of the line, `/* ... */` as one space, a string or character
    /// literal (escapes honoured) as its empty quotes, so a `//` inside a
    /// string does not hide code and a comment marker inside a comment
    /// does not open another. A `'` after a letter or digit is a digit
    /// separator (`1'000`), not a literal. No pinned file has a raw string.
    static func stripComments(_ text: String) -> String {
        let c = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        func at(_ k: Int) -> Unicode.Scalar? { k < c.count ? c[k] : nil }
        while i < c.count {
            let ch = c[i]
            if ch == "/" && at(i + 1) == "/" {
                while i < c.count && c[i] != "\n" { i += 1 }
            } else if ch == "/" && at(i + 1) == "*" {
                i += 2
                while i < c.count && !(c[i] == "*" && at(i + 1) == "/") { i += 1 }
                i = min(i + 2, c.count)
                out.append(" ")
            } else if ch == "\"" || (ch == "'" && !(i > 0 && (c[i - 1].properties.isAlphabetic
                                                               || ("0"..."9").contains(c[i - 1])))) {
                out.append(ch)
                i += 1
                while i < c.count && c[i] != ch && c[i] != "\n" {
                    i += c[i] == "\\" ? 2 : 1
                }
                if i < c.count && c[i] == ch { out.append(ch); i += 1 }
            } else {
                out.append(ch)
                i += 1
            }
        }
        return String(out)
    }

    static func strippedSource(_ file: String) throws -> String {
        stripComments(try String(contentsOf: dspDirectory.appendingPathComponent(file), encoding: .utf8))
    }

    static func isIdentifier(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }

    /// A spelling counts only where it is not the tail of a longer name:
    /// `saturate(` inside `gdsp::saturate(` counts unless `qualifiedToo` is
    /// false (then a `::` before it also excludes it). Used for the local
    /// helper counts.
    static func occurrences(of needle: String, in text: String, qualifiedToo: Bool = true) -> Int {
        var count = 0
        var from = text.startIndex
        while let r = text.range(of: needle, range: from..<text.endIndex) {
            let excluded = r.lowerBound > text.startIndex && {
                let c = text[text.index(before: r.lowerBound)]
                return isIdentifier(c) || (!qualifiedToo && c == ":")
            }()
            if !excluded { count += 1 }
            from = r.upperBound
        }
        return count
    }

    /// Matches of `pattern` (an ICU regular expression) in `text`.
    static func matches(_ pattern: String, in text: String) -> Int {
        // The patterns are built here from fixed names: a failure is a bug.
        let re = try! NSRegularExpression(pattern: pattern)
        return re.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    static let identifierChar = "[A-Za-z0-9_]"

    /// The uses of libm function `name` in `text`, counted as whole-word
    /// identifier tokens whatever follows (review): `name`, `namef`, `namel`
    /// and `__builtin_name` / `__builtin_namef` / `__builtin_namel`, so
    /// `std::exp (x)`, `exp\n(x)` and `&std::expf` all count.
    static func calls(of name: String, in text: String) -> Int {
        matches("(?<!\(identifierChar))(?:__builtin_)?\(name)[fl]?(?!\(identifierChar))", in: text)
    }

    /// Whole-word occurrences of `word` (neither neighbour an identifier
    /// character): `Biquad b;` counts, `SwiftBiquad` and `BiquadFilter` do
    /// not. A qualified word (`gdsp::saturate`) allows whitespace around
    /// its `::`.
    static func wholeWord(_ word: String, in text: String) -> Int {
        let body = word.components(separatedBy: "::").map(NSRegularExpression.escapedPattern(for:))
            .joined(separator: "\\s*::\\s*")
        return matches("(?<!\(identifierChar))\(body)(?!\(identifierChar))", in: text)
    }

    /// A voice helper's uses, as whole-word tokens.
    static func helperUses(_ helper: String, in text: String) -> Int { wholeWord(helper, in: text) }

    /// `text` with `file`'s exemptions removed, and a message for each
    /// exemption not found exactly its expected number of times.
    static func applyingExemptions(_ list: [Exemption], to text: String) -> (text: String, problems: [String]) {
        var searched = text
        var problems: [String] = []
        for e in list {
            let n = searched.components(separatedBy: e.text).count - 1
            if n != e.count { problems.append("exemption \(e.text) found \(n) time(s), expected \(e.count)") }
            searched = searched.replacingOccurrences(of: e.text, with: " ")
        }
        return (searched, problems)
    }

    /// The pin's mismatches for one file's stripped text: per libm name,
    /// `<file>: <name> x <found>, pending <n>`, and any Darwin internal.
    static func libmMismatches(file: String, text: String, pending list: [Pending] = pendingSites,
                               exemptions ex: [Exemption] = []) -> [String] {
        let (searched, problems) = applyingExemptions(ex, to: text)
        var found = problems.map { "\(file): \($0)" }
        for name in libmNames {
            let n = calls(of: name, in: searched)
            let p = pending(file, name, in: list)
            if n != p { found.append("\(file): \(name) x \(n), pending \(p)") }
        }
        for darwin in darwinInternals {
            let n = wholeWord(darwin, in: searched)
            if n != 0 { found.append("\(file): \(darwin) x \(n), pending 0") }
        }
        for banned in bannedSpellings {
            let n = matches(banned.pattern, in: searched)
            if n != 0 { found.append("\(file): \(banned.name) x \(n), banned") }
        }
        return found
    }

    @Test("every non-voice file spells no libm call but its pending ones", arguments: pinnedFiles)
    func noDarwinLibmAtPortableSites(file: String) throws {
        let text = try Self.strippedSource(file)
        #expect(!text.isEmpty)
        let found = Self.libmMismatches(file: file, text: text, exemptions: Self.exemptions[file] ?? [])
        #expect(found.isEmpty, "\(found.joined(separator: "; "))")
    }

    @Test("no voice-only DSPCore helper in a non-voice file but its pending ones", arguments: pinnedFiles)
    func noVoiceHelperInFxFiles(file: String) throws {
        let (text, problems) = Self.applyingExemptions(Self.exemptions[file] ?? [], to: try Self.strippedSource(file))
        var found = problems
        for helper in Self.voiceHelpers {
            let n = Self.helperUses(helper, in: text)
            let p = Self.pending(file, helper)
            if n != p { found.append("\(file): \(helper) x \(n), pending \(p)") }
        }
        #expect(found.isEmpty, "\(found.joined(separator: "; "))")
    }

    @Test("unqualified saturate( and modulated( counts are pinned", arguments: pinnedFiles)
    func localHelperCountsPinned(file: String) throws {
        let text = try Self.strippedSource(file)
        for name in ["saturate", "modulated"] {
            let n = Self.occurrences(of: "\(name)(", in: text, qualifiedToo: false)
            let expected = Self.expectedLocalHelperCalls[file]?[name] ?? 0
            #expect(n == expected, "\(file): unqualified \(name)( x \(n), expected \(expected)")
        }
    }

    /// A column-0 line of a header that declares something, and its
    /// declared name: the last word before the first `(`, `{`, `=`, `;` or
    /// `:` (so `struct A : B`, `inline Rng streamRng(` and
    /// `const EngineInfo *engineInfo(` give `A`, `streamRng`, `engineInfo`).
    /// Preprocessor lines, `namespace`, `static_assert`, `template`,
    /// `extern` and closing braces declare nothing.
    static func declaredName(_ line: Substring) -> String? {
        guard let first = line.first, first.isLetter || first == "_" else { return nil }
        for skip in ["namespace", "static_assert", "template", "extern", "using namespace"]
        where line.hasPrefix(skip) { return nil }
        let head = line.prefix { !"({=;:".contains($0) }
        return head.split { !isIdentifier($0) }.last.map { String($0) }
    }

    /// Every top-level name declared in `text` (a header, comments
    /// stripped).
    static func declaredNames(in text: String) -> Set<String> {
        Set(text.split(separator: "\n", omittingEmptySubsequences: false).compactMap(declaredName))
    }

    /// The top-level definitions of `name` in `text`: from each column-0
    /// line whose declared name is `name`, to its matching closing brace,
    /// or to its `;` if that comes before any `{`.
    static func definitions(of name: String, in text: String) -> [String] {
        var out: [String] = []
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
            if declaredName(text[lineStart..<lineEnd]) == name {
                var i = lineStart
                var depth = 0
                var end = text.endIndex
                scan: while i < text.endIndex {
                    switch text[i] {
                    case "{": depth += 1
                    case "}":
                        depth -= 1
                        if depth == 0 { end = text.index(after: i); break scan }
                    case ";" where depth == 0: end = text.index(after: i); break scan
                    default: break
                    }
                    i = text.index(after: i)
                }
                out.append(String(text[lineStart..<end]))
            }
            lineStart = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
        }
        return out
    }

    static func libmCallCount(in text: String) -> Int {
        libmNames.reduce(0) { $0 + calls(of: $1, in: text) }
            + darwinInternals.reduce(0) { $0 + wholeWord($1, in: text) }
    }

    @Test("the voice-header helpers FX code may use are libm-free")
    func fxUsedCoreHelpersAreLibmFree() throws {
        let headers = try Self.voiceHeaders.map { try Self.strippedSource($0) }
        for helper in Self.fxUsedCoreHelpers {
            let defs = headers.flatMap { Self.definitions(of: helper, in: $0) }
            #expect(!defs.isEmpty, "\(helper): no definition found in the voice headers")
            for d in defs {
                #expect(Self.libmCallCount(in: d) == 0, "\(helper) calls libm: \(d.prefix(200))")
            }
        }
    }

    /// Review: the helper sets come from the tree. Every top-level name of
    /// the voice headers is in exactly one of `voiceHelpers` and
    /// `fxUsedCoreHelpers`, so a new helper fails here until it is
    /// classified (and, if FX-safe, checked libm-free above).
    @Test("every voice-header name is classified")
    func voiceHeaderNamesClassified() throws {
        var declared = Set<String>()
        for h in Self.voiceHeaders { declared.formUnion(Self.declaredNames(in: try Self.strippedSource(h))) }
        let voice = Set(Self.voiceHelpers.map(Self.helperName))
        let fx = Set(Self.fxUsedCoreHelpers)
        #expect(voice.isDisjoint(with: fx), "in both sets: \(voice.intersection(fx).sorted())")
        #expect(declared.subtracting(voice).subtracting(fx).isEmpty,
                "unclassified: \(declared.subtracting(voice).subtracting(fx).sorted())")
        #expect(voice.union(fx).subtracting(declared).isEmpty,
                "not declared in the voice headers: \(voice.union(fx).subtracting(declared).sorted())")
        #expect(Self.fxUsedCoreHelpers.count == fx.count, "duplicate fxUsedCoreHelpers entry")
    }

    @Test("the source pin covers every non-voice file")
    func sourcePinCoversEveryNonVoiceFile() throws {
        let fm = FileManager.default
        // M1: an unreadable directory fails here.
        let listing = try #require(Self.dspListing, "Sources/GroovyDSP could not be listed")
        #expect(!listing.isEmpty)
        // M2: the only subdirectory is include, holding the C header and
        // the module map, so a flat listing sees every source file.
        let subdirectories = listing.filter {
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: Self.dspDirectory.appendingPathComponent($0).path, isDirectory: &isDir)
                && isDir.boolValue
        }
        #expect(subdirectories == ["include"])
        let include = try fm.contentsOfDirectory(atPath: Self.dspDirectory.appendingPathComponent("include").path)
        #expect(include.sorted() == ["GroovyDSP.h", "module.modulemap"])
        // M3: every exemption carries a reason and a positive count.
        for (file, list) in Self.exemptions {
            for e in list {
                #expect(!e.reason.trimmingCharacters(in: .whitespaces).isEmpty && e.count > 0 && !e.text.isEmpty,
                        "\(file): exemption \(e.text)")
            }
        }
        for v in Self.voiceFiles {
            #expect(fm.fileExists(atPath: Self.dspDirectory.appendingPathComponent(v).path), "voice file \(v) missing")
            #expect(!Self.pinnedFiles.contains(v), "voice file \(v) is pinned")
        }
        #expect(Self.voiceFiles.count == 36)
        let families = listing.filter {
            $0.hasSuffix(".cpp") && ($0.hasPrefix("Reverb") || $0.hasPrefix("Delay") || $0.hasPrefix("Master"))
        }
        // Reverb.cpp + 6 reverbs, Delay.cpp + 4 delays, Master.cpp + 6
        // stages (M6: exact, so a lost file shows).
        #expect(families.count == 19)
        for f in ["Filter.cpp", "Filter.h", "Ladder.cpp", "Scream.cpp", "PitchShift.cpp", "TrackFX.cpp", "Envelope.h",
                  "Delay.cpp", "PortableMath.h", "PortableMathD.h", "include/GroovyDSP.h"] + families {
            #expect(Self.pinnedFiles.contains(f), "\(f) is not pinned")
        }
        let listed = Set(Self.pendingSites.map(\.file)).union(Self.exemptions.keys)
            .union(Self.expectedLocalHelperCalls.keys)
        for f in listed { #expect(Self.pinnedFiles.contains(f), "\(f) is listed but not pinned") }
        for p in Self.pendingSites {
            #expect(Self.libmNames.contains(p.function) || Self.voiceHelpers.contains(p.function),
                    "pending \(p.file) \(p.function) names neither a libm function nor a voice helper")
            #expect(p.count > 0 && (4...10).contains(p.task), "pending \(p.file) \(p.function): count or task")
        }
    }

    @Test("the source pin sees a call and skips a comment")
    func sourcePinSelfTest() throws {
        #expect(Self.occurrences(of: "tanhf(", in: "x = tanhf(y) + portableTanhf(z);") == 1)
        #expect(Self.occurrences(of: "std::sin(", in: "a = std::sin(w0); b = std::sin(w1);") == 2)
        #expect(Self.calls(of: "log1p", in: "a = __builtin_log1p(x) + std::log1p(y);") == 2)
        #expect(Self.calls(of: "log", in: "portableLog(x) + fastLog2(y) + log(z)") == 1)
        #expect(Self.calls(of: "log", in: "log10(x) + log1p(y) + logf(z) + ::logl(w)") == 2)
        #expect(Self.calls(of: "tan", in: "tanh(x) + atan(y) + tanf(z)") == 1)
        #expect(Self.calls(of: "exp", in: "std::exp(a) + exp2(b) + expm1(c) + __builtin_expf(d)") == 2)
        // Tokens, whatever follows (review).
        #expect(Self.calls(of: "exp", in: "a = std::exp (x);") == 1)
        #expect(Self.calls(of: "exp", in: "a = exp\n(x);") == 1)
        #expect(Self.calls(of: "exp", in: "auto f = &std::expf;") == 1)
        #expect(Self.calls(of: "exp", in: "a = __builtin_expl(x);") == 1)
        #expect(Self.calls(of: "exp", in: "a = expo(x) + myexp(y) + exp_(z);") == 0)
        // The scanner: a comment marker inside a comment or a string.
        #expect(Self.calls(of: "exp", in: Self.stripComments("a // see /* x\nstd::exp(y)")) == 1)
        #expect(Self.calls(of: "exp", in: Self.stripComments("s = \"a//b\"; std::exp(y)")) == 1)
        #expect(Self.calls(of: "exp", in: Self.stripComments("s = \"q\\\"//\"; t = '\\''; std::exp(y)")) == 1)
        #expect(Self.calls(of: "exp", in: Self.stripComments("s = \"std::exp(y)\"; c = '/'; n = 1'000;")) == 0)
        #expect(Self.calls(of: "exp", in: Self.stripComments("n = 1'000; std::exp(y)")) == 1)

        // Every form of a call is seen, and the portable functions and other
        // names ending in a libm name are not.
        let probe = "probe"
        for call in ["std::tanh(x)", "tanhf(x)", "tanh(x)", "::tanh(x)", "__builtin_tanhf(x)", "__builtin_tanh(x)",
                     "std::sin(x)", "sinf(x)", "sin(x)", "__builtin_sinf(x)", "std::cos(x)", "cosf(x)", "cos(x)",
                     "std::exp(x)", "expf(x)", "exp(x)", "__builtin_expf(x)", "std::exp2(x)", "exp2f(x)", "exp2(x)",
                     "std::log10(x)", "log10f(x)", "log10(x)", "__builtin_log10f(x)", "std::pow(a, b)", "powf(a, b)",
                     "pow(a, b)", "__builtin_powf(a, b)", "__exp10f(x)", "__sincosf_stret(x)", "std::sinf(x)",
                     "std::log(x)", "logf(x)", "std::log1p(x)", "std::tan(x)", "tanf(x)", "std::atan2(y, x)",
                     "std::sinh(x)", "std::expm1(x)", "std::cbrt(x)", "std::hypot(a, b)", "std::fma(a, b, c)",
                     "std::erf(x)", "std::lgamma(x)", "std::remainder(a, b)", "std::powl(a, b)",
                     "std::asinh(x)", "acoshf(x)", "std::atanh(x)"] {
            #expect(!Self.libmMismatches(file: probe, text: "float y = \(call);").isEmpty, "\(call) passed the pin")
        }
        for fine in ["portableTanhScalar(x)", "portableSin(x)", "portableExp10(x)", "portableLog10(x)", "swiftExp(x)",
                     "portableLog(x)", "portablePowD(a, b)", "std::sqrt(x)", "std::fabs(x)", "std::floor(x)",
                     "std::ceil(x)", "std::fmod(a, b)", "std::copysign(a, b)", "std::lround(x)", "std::lrint(x)",
                     "std::nearbyint(x)", "std::isfinite(x)", "s.airL.process(x)", "kInv2 * x", "fastLog2(x)"] {
            #expect(Self.libmMismatches(file: probe, text: "float y = \(fine);").isEmpty, "\(fine) tripped the pin")
        }
        // Review M-c: <complex>, Accelerate, vDSP and vForce are banned outright.
        for banned in ["#include <complex>", "# include < complex.h >", "std::complex<float> z;", "double _Complex z;",
                       "#include <Accelerate/Accelerate.h>", "vDSP_vadd(a, 1, b, 1, c, 1, n);",
                       "vvtanhf(y, x, &n);", "vvsinf (y, x, &n);"] {
            #expect(!Self.libmMismatches(file: probe, text: banned).isEmpty, "\(banned) passed the pin")
        }
        for fine in ["float vv = 1;", "vvalue = 2;", "int complexity = 3;", "// vDSP_vadd(a)\n", "s.vv(x);"] {
            #expect(Self.libmMismatches(file: probe, text: Self.stripComments(fine)).isEmpty, "\(fine) tripped the pin")
        }
        #expect(Self.stripComments("a /* tanhf(x) */ b // sinf(y)\nc").contains("tanhf") == false)
        #expect(Self.stripComments("a /* tanhf(x) */ b // sinf(y)\nc").contains("sinf") == false)
        #expect(Self.stripComments("a /* x\ny */ tanhf(z)").contains("tanhf(z)"))
        // A commented call is not counted.
        #expect(Self.libmMismatches(file: probe, text: Self.stripComments("x = 1; // std::exp(y)\n/* tanhf(z) */")).isEmpty)

        // Pending counts must match exactly, in either direction.
        let one = [Pending(file: probe, function: "exp", count: 1, task: 4)]
        #expect(Self.libmMismatches(file: probe, text: "a = std::exp(x);", pending: one).isEmpty)
        #expect(Self.libmMismatches(file: probe, text: "a = 1;", pending: one) == ["probe: exp x 0, pending 1"])
        #expect(Self.libmMismatches(file: probe, text: "a = std::exp(x) + expf(y);", pending: one)
                == ["probe: exp x 2, pending 1"])
        // Entries split by task are summed.
        let split = one + [Pending(file: probe, function: "exp", count: 1, task: 7)]
        #expect(Self.libmMismatches(file: probe, text: "a = std::exp(x) + expf(y);", pending: split).isEmpty)

        // An exemption is its exact text, its count of times: another call
        // beside it, a changed argument or an extra copy all fail.
        let ex = [Exemption(text: "std::pow(mu / 100.0f, 0.25f)", count: 1, reason: "probe")]
        #expect(Self.libmMismatches(file: probe, text: "m = std::pow(mu / 100.0f, 0.25f);", exemptions: ex).isEmpty)
        #expect(!Self.libmMismatches(file: probe, text: "m = std::pow(mu / 100.0f, 0.25f) + std::pow(a, b);",
                                     exemptions: ex).isEmpty)
        #expect(!Self.libmMismatches(file: probe, text: "m = std::pow(mu / 100.0f, 0.5f);", exemptions: ex).isEmpty)
        #expect(!Self.libmMismatches(file: probe, text: "m = std::pow(mu / 100.0f, 0.25f) + std::pow(mu / 100.0f, 0.25f);",
                                     exemptions: ex).isEmpty)
        #expect(!Self.libmMismatches(file: probe, text: "m = 1;", exemptions: ex).isEmpty)

        // Voice helpers: whole words and the qualified spellings only.
        #expect(Self.helperUses("Biquad", in: "Biquad b;") == 1)
        #expect(Self.helperUses("Biquad", in: "SwiftBiquad s; BiquadFilter f; PortableBiquad p;") == 0)
        #expect(Self.helperUses("tanhXdX", in: "tanhXdX(x) + tanhXdXf(y)") == 1)
        #expect(Self.helperUses("gdsp::saturate", in: "gdsp::saturate(x, d) + saturate(y, d)") == 1)
        #expect(Self.helperUses("gdsp::saturate", in: "gdsp :: saturate (x, d) + mygdsp::saturate(y)") == 1)
        #expect(Self.helperName("gdsp::saturate") == "saturate")
        #expect(Self.occurrences(of: "saturate(", in: "gdsp::saturate(x) + saturate(y) + s.saturate(z)",
                                 qualifiedToo: false) == 2)

        // Definitions are extracted to their closing brace or semicolon.
        let core = "inline float a(float x) {\n    return std::exp(x);\n}\ninline constexpr float kB = 1.0f;\n"
            + "struct C {\n    float f() { return 0; }\n};\ninline C makeC() { return C{}; }\n"
        #expect(Self.definitions(of: "a", in: core) == ["inline float a(float x) {\n    return std::exp(x);\n}"])
        #expect(Self.definitions(of: "kB", in: core) == ["inline constexpr float kB = 1.0f;"])
        #expect(Self.definitions(of: "C", in: core) == ["struct C {\n    float f() { return 0; }\n}"])
        #expect(Self.libmCallCount(in: Self.definitions(of: "a", in: core)[0]) == 1)
        #expect(Self.declaredNames(in: core) == ["a", "kB", "C", "makeC"])
        #expect(Self.declaredName("const EngineInfo *engineInfo(int32_t engine);") == "engineInfo")
        #expect(Self.declaredName("struct A : B {") == "A")
        #expect(Self.declaredName("static_assert(sizeof(X) < 4);") == nil)

        // A call planted in a copy of a real pinned file's text is seen.
        let filter = try Self.strippedSource("Filter.cpp")
        let before = Self.calls(of: "exp", in: filter)
        #expect(Self.calls(of: "exp", in: filter + "\nfloat planted(float x) { return __builtin_expf(x); }\n") == before + 1)
        #expect(!Self.libmMismatches(file: "Filter.cpp", text: filter + "\nfloat p = __builtin_expf(x);\n").isEmpty)
    }

    // MARK: scalar tanh

    /// Ruling 8: the branched tanh the master stages call per sample gives
    /// the bits of the branch-free `portableTanh` (the soft clip's, pinned
    /// by `PortableTanhTests`) for every input: about 11M values in
    /// [0, 10], their negatives and the special values.
    @Test func scalarTanhMatches() {
        var differing = 0
        var first = ""
        func check(_ x: Float) {
            if gdsp_portable_tanh_scalar(x).bitPattern != gdsp_portable_tanh(x).bitPattern {
                differing += 1
                if first.isEmpty { first = "\(x) (0x\(String(x.bitPattern, radix: 16)))" }
            }
        }
        for x in PortableTanhTests.tanhSweep { check(x); check(-x) }
        for x in PortableTanhTests.specials { check(x); check(-x) }
        for b in stride(from: UInt32(0), through: 0x7F80_0000, by: 4099) {
            check(Float(bitPattern: b)); check(Float(bitPattern: b | 0x8000_0000))
        }
        #expect(differing == 0, "\(differing) inputs differ; first: \(first)")
    }

    // MARK: fixed site arguments (a report, review M3)

    /// The fixed arguments of the factory sites: w0 of the 20, 30 and 120 Hz
    /// filters and of the Transformer core resonances at each rate, as the
    /// factories compute it. Prints the portable functions against Darwin's
    /// `sinf` / `cosf`; a report for the task, not an assertion.
    @Test func fixedSiteArguments() {
        var lines: [String] = []
        var mismatches = 0
        for rate in [Float(44100), 48000, 96000] {
            for hz in [Float(20), 30, 120, 7000, 9000, 10000, 12000] {
                let w0 = 2 * Float.pi * min(hz, rate * 0.49) / rate
                let ps = gdsp_portable_sin(w0), pc = gdsp_portable_cos(w0)
                let ls = sinf(w0), lc = cosf(w0)
                let same = ps.bitPattern == ls.bitPattern && pc.bitPattern == lc.bitPattern
                if !same { mismatches += 1 }
                lines.append("PORTABLEMATH site \(Int(hz)) Hz at \(Int(rate)): sin "
                    + "\(String(ps.bitPattern, radix: 16)) / libm \(String(ls.bitPattern, radix: 16)), cos "
                    + "\(String(pc.bitPattern, radix: 16)) / libm \(String(lc.bitPattern, radix: 16))"
                    + (same ? "" : "  DIFFERS"))
            }
        }
        for l in lines { print(l) }
        print("PORTABLEMATH fixed site arguments: \(mismatches) of \(lines.count) differ from Darwin sinf / cosf")
    }

    // MARK: golden

    /// The trig inputs: 0, -0, the octant edges k pi / 4 for k = -8...8, pi,
    /// w0 near Nyquist, tiny, large, the reduction's last in-range values
    /// and the specials.
    static func trigInputs() -> [Float] {
        var xs: [Float] = [0, -0.0]
        for k in -8...8 { xs.append(Float(Double(k) * Double.pi / 4)) }
        xs += [Float.pi, 2.83, 2 * Float.pi * 0.49, 1e-6, -1e-6, 100, -100, 8191, 8192.5, 1_048_575,
               1_048_576, 3e7, Float(bitPattern: 0x7FC0_0000), .infinity, -.infinity]
        return xs
    }

    static let exp2Inputs: [Float] = [
        -126.5, -126, -125.5, -2.5, -1, -0.5, 0, -0.0, 0.5, 1, 2.5, 127.9, 128, 1e-6, -1e-6, 10.25,
        Float(bitPattern: 0x7FC0_0000), .infinity, -.infinity,
    ]

    /// (input bits, sin bits, cos bits), recorded once from the
    /// implementation (macOS arm64, 2026-12-13). The cross-platform pin: a
    /// build with another libm or compiler checks itself against it.
    static let goldenTrig: [(UInt32, UInt32, UInt32)] = [
        (0x00000000, 0x00000000, 0x3F800000), (0x80000000, 0x80000000, 0x3F800000),
        (0xC0C90FDB, 0xB43BBD2E, 0x3F800000), (0xC0AFEDDF, 0x3F3504F5, 0x3F3504F1),
        (0xC096CBE4, 0x3F800000, 0x324CDE2E), (0xC07B53D1, 0x3F3504F2, 0xBF3504F4),
        (0xC0490FDB, 0x33BBBD2E, 0xBF800000), (0xC016CBE4, 0xBF3504F3, 0xBF3504F3),
        (0xBFC90FDB, 0xBF800000, 0xB33BBD2E), (0xBF490FDB, 0xBF3504F3, 0x3F3504F3),
        (0x00000000, 0x00000000, 0x3F800000), (0x3F490FDB, 0x3F3504F3, 0x3F3504F3),
        (0x3FC90FDB, 0x3F800000, 0xB33BBD2E), (0x4016CBE4, 0x3F3504F3, 0xBF3504F3),
        (0x40490FDB, 0xB3BBBD2E, 0xBF800000), (0x407B53D1, 0xBF3504F2, 0xBF3504F4),
        (0x4096CBE4, 0xBF800000, 0x324CDE2E), (0x40AFEDDF, 0xBF3504F5, 0x3F3504F1),
        (0x40C90FDB, 0x343BBD2E, 0x3F800000), (0x40490FDA, 0x34222169, 0xBF800000),
        (0x40351EB8, 0x3E9CF768, 0xBF73AC36), (0x40450A6A, 0x3D809869, 0xBF7F7EAE),
        (0x358637BD, 0x358637BD, 0x3F800000), (0xB58637BD, 0xB58637BD, 0x3F800000),
        (0x42C80000, 0xBF01A12E, 0x3F5CC0EE), (0xC2C80000, 0x3F01A12E, 0x3F5CC0EE),
        (0x45FFF800, 0xBF43546A, 0xBF2579D9), (0x46000200, 0xBF32E0E7, 0x3F372298),
        (0x497FFFF0, 0xBF1D9959, 0x3F49BD23), (0x49800000, 0x00000000, 0x3F800000),
        (0x4BE4E1C0, 0x00000000, 0x3F800000), (0x7FC00000, 0x7FC00000, 0x7FC00000),
        (0x7F800000, 0x7FC00000, 0x7FC00000), (0xFF800000, 0x7FC00000, 0x7FC00000),
    ]

    /// (input bits, exp2 bits), recorded as `goldenTrig`.
    static let goldenExp2: [(UInt32, UInt32)] = [
        (0xC2FD0000, 0x00000000), (0xC2FC0000, 0x00800000), (0xC2FB0000, 0x00B504F3),
        (0xC0200000, 0x3E3504F3), (0xBF800000, 0x3F000000), (0xBF000000, 0x3F3504F3),
        (0x00000000, 0x3F800000), (0x80000000, 0x3F800000), (0x3F000000, 0x3FB504F3),
        (0x3F800000, 0x40000000), (0x40200000, 0x40B504F3), (0x42FFCCCD, 0x7F6EDB51),
        (0x43000000, 0x7F800000), (0x358637BD, 0x3F800006), (0xB58637BD, 0x3F7FFFF4),
        (0x41240000, 0x449837F0), (0x7FC00000, 0x7FC00000), (0x7F800000, 0x7F800000),
        (0xFF800000, 0x00000000),
    ]

    static func hex(_ v: UInt32) -> String { "0x" + String(v, radix: 16, uppercase: true).leftPad(8) }

    @Test func goldenSinCosExp2() {
        let xs = Self.trigInputs()
        if ProcessInfo.processInfo.environment["GROOVY_PORTABLE_GOLDEN"] == "1" {
            for x in xs {
                print("GOLDENTRIG (\(Self.hex(x.bitPattern)), \(Self.hex(gdsp_portable_sin(x).bitPattern)), "
                    + "\(Self.hex(gdsp_portable_cos(x).bitPattern))),")
            }
            for x in Self.exp2Inputs {
                print("GOLDENEXP2 (\(Self.hex(x.bitPattern)), \(Self.hex(gdsp_portable_exp2(x).bitPattern))),")
            }
        }
        #expect(Self.goldenTrig.count == xs.count)
        for (i, g) in Self.goldenTrig.enumerated() where i < xs.count {
            #expect(g.0 == xs[i].bitPattern, "golden trig input \(i)")
            let x = Float(bitPattern: g.0)
            #expect(gdsp_portable_sin(x).bitPattern == g.1, "sin(\(x))")
            #expect(gdsp_portable_cos(x).bitPattern == g.2, "cos(\(x))")
        }
        #expect(Self.goldenExp2.count == Self.exp2Inputs.count)
        for (i, g) in Self.goldenExp2.enumerated() where i < Self.exp2Inputs.count {
            #expect(g.0 == Self.exp2Inputs[i].bitPattern, "golden exp2 input \(i)")
            let x = Float(bitPattern: g.0)
            #expect(gdsp_portable_exp2(x).bitPattern == g.1, "exp2(\(x))")
        }
    }

    // MARK: accuracy

    /// The accuracy bar of every sweep below, in ulps of the float result.
    /// A double evaluation rounded once to float cannot do better than
    /// half an ulp; the largest any sweep measures is 0.5005 (0.50036,
    /// log10 near 1.42; 0.50008, exp), so the bar sits just above it.
    static let ulpBar = 0.51

    /// The error of `p` against the reference `r` in float ulps. Plan R-5:
    /// a non-finite result or reference counts as a failure (infinite
    /// error) unless both are non-finite of the same class (both NaN, or
    /// infinities of the same sign); before, its NaN error was skipped. The
    /// reference is classified as the float it rounds to (review M4a: a
    /// double above the float range is a float infinity), and the error is
    /// divided by the smaller of the two ulps (M4b: at a binade edge the
    /// result's ulp can be twice the reference's).
    static func ulpError(_ p: Float, _ r: Double) -> Double {
        let rf = Float(r)
        if p.isFinite && rf.isFinite { return abs(Double(p) - r) / Double(min(p.ulp, rf.ulp)) }
        if p.isNaN && rf.isNaN { return 0 }
        if p.isInfinite && rf.isInfinite && (p < 0) == (rf < 0) { return 0 }
        return .infinity
    }

    /// The largest error of `f` against the double reference over `count`
    /// evenly spaced points of `range`, in ulps of the float result.
    static func maxUlp(_ f: (Float) -> Float, _ ref: (Double) -> Double, _ range: ClosedRange<Double>,
                       count: Int) -> (ulp: Double, at: Float) {
        var worst = 0.0
        var at: Float = 0
        for i in 0..<count {
            let x = Float(range.lowerBound + (range.upperBound - range.lowerBound) * Double(i) / Double(count - 1))
            let u = ulpError(f(x), ref(Double(x)))
            if u > worst { worst = u; at = x }
        }
        return (worst, at)
    }

    /// Review focus 5: dense sweeps of each site's range, the octant edges
    /// and the zeros of sin and cos included (where a float-only reduction
    /// loses bits), against double libm.
    @Test func accuracy() {
        let twoPi = 2 * Double.pi
        let s = Self.maxUlp(gdsp_portable_sin, Foundation.sin, -twoPi...twoPi, count: 200_001)
        let c = Self.maxUlp(gdsp_portable_cos, Foundation.cos, -twoPi...twoPi, count: 200_001)
        let e = Self.maxUlp(gdsp_portable_exp2, Foundation.exp2, -10...10, count: 100_001)
        // Past the sites' ranges: the whole reduction range and the whole
        // exp2 domain.
        let sWide = Self.maxUlp(gdsp_portable_sin, Foundation.sin, -1_048_575...1_048_575, count: 400_001)
        let cWide = Self.maxUlp(gdsp_portable_cos, Foundation.cos, -1_048_575...1_048_575, count: 400_001)
        let eWide = Self.maxUlp(gdsp_portable_exp2, Foundation.exp2, -126...127.99, count: 400_001)
        print("PORTABLEMATH sin max \(s.ulp) ulp at \(s.at), cos \(c.ulp) at \(c.at), exp2 \(e.ulp) at \(e.at); "
            + "wide: sin \(sWide.ulp) at \(sWide.at), cos \(cWide.ulp) at \(cWide.at), exp2 \(eWide.ulp) at \(eWide.at)")
        for v in [s.ulp, c.ulp, e.ulp, sWide.ulp, cWide.ulp, eWide.ulp] { #expect(v <= Self.ulpBar) }
    }

    /// The edges themselves: every float within 64 ulps of each k pi / 4
    /// (k = 1...8) and of the Nyquist-side w0, where an octant reduction
    /// could select the wrong polynomial or sign.
    @Test func accuracyAtOctantEdges() {
        var worst = 0.0
        var at: Float = 0
        var centres: [Float] = (1...8).map { Float(Double($0) * Double.pi / 4) }
        centres.append(2 * Float.pi * 0.49)
        for centre in centres {
            for d in -64...64 {
                let x = Float(bitPattern: UInt32(Int(centre.bitPattern) + d))
                for sign in [Float(1), -1] {
                    let v = sign * x
                    let us = Self.ulpError(gdsp_portable_sin(v), Foundation.sin(Double(v)))
                    let uc = Self.ulpError(gdsp_portable_cos(v), Foundation.cos(Double(v)))
                    if us > worst { worst = us; at = v }
                    if uc > worst { worst = uc; at = v }
                }
            }
        }
        print("PORTABLEMATH octant edges max \(worst) ulp at \(at)")
        #expect(worst <= Self.ulpBar)
    }

    /// `gdsp_portable_sin_scalar` (Tape's wow / flutter) is
    /// `gdsp_portable_sin` bit for bit: every 211th float bit pattern of
    /// both signs (about 20M values, the range above 2^20, the infinities
    /// and the NaNs included) and a dense run over the phases Tape passes.
    @Test func scalarSinMatches() {
        var bad = 0
        var b: UInt32 = 0
        while true {
            let x = Float(bitPattern: b)
            if gdsp_portable_sin_scalar(x).bitPattern != gdsp_portable_sin(x).bitPattern { bad += 1 }
            let (n, over) = b.addingReportingOverflow(211)
            if over { break }
            b = n
        }
        for i in 0...2_000_000 {
            let x = 2 * Float.pi * Float(i) / 2_000_000
            if gdsp_portable_sin_scalar(x).bitPattern != gdsp_portable_sin(x).bitPattern { bad += 1 }
        }
        for x in [Float(0), -0.0, .infinity, -.infinity, Float(bitPattern: 0x7FC0_1234), Float(bitPattern: 0xFFC0_0001)] {
            if gdsp_portable_sin_scalar(x).bitPattern != gdsp_portable_sin(x).bitPattern { bad += 1 }
        }
        #expect(bad == 0)
    }

    // MARK: exp, 10^x, log10 (ruling 7 (d))

    static let expInputs: [Float] = [
        0, -0.0, 1, -1, 0.5, -0.5, 1e-6, -1e-6, -2.2675737e-5, -4.5351473e-3, -0.22675737, 10, -10, 88, 88.72, 88.7228394,
        -87.25, Float(-87.25).nextDown, -100, 100, Float(bitPattern: 0x7FC0_0000), .infinity, -.infinity,
    ]
    static let exp10Inputs: [Float] = [
        0, -0.0, 1, -1, 2, -2, 0.05, -0.05, 0.075, 1.2, -1.2, -6, 6, 0.30103, 38, 38.5, 38.5318413, -37.875,
        Float(-37.875).nextDown, -40, 40, Float(bitPattern: 0x7FC0_0000), .infinity, -.infinity,
    ]
    static let log10Inputs: [Float] = [
        1, 10, 100, 0.1, 1e-6, 2, 0.5, 0.70710677, 0.7071068, 1.4142135, Float(1).nextUp, Float(1).nextDown, 8,
        .leastNormalMagnitude, .leastNonzeroMagnitude, Float(bitPattern: 0x0040_0000), .greatestFiniteMagnitude,
        0, -0.0, -1, Float(bitPattern: 0x7FC0_0000), .infinity, -.infinity,
    ]

    /// (input bits, output bits), recorded as `goldenTrig`.
    static let goldenExp: [(UInt32, UInt32)] = [
        (0x00000000, 0x3F800000), (0x80000000, 0x3F800000), (0x3F800000, 0x402DF854),
        (0xBF800000, 0x3EBC5AB2), (0x3F000000, 0x3FD3094C), (0xBF000000, 0x3F1B4598),
        (0x358637BD, 0x3F800008), (0xB58637BD, 0x3F7FFFEF), (0xB7BE37C6, 0x3F7FFE84),
        (0xBB949B93, 0x3F7ED775), (0xBE683316, 0x3F4C0FAC), (0x41200000, 0x46AC14EE),
        (0xC1200000, 0x383E6BCE), (0x42B00000, 0x7EF882B7), (0x42B170A4, 0x7F7F4648),
        (0x42B17218, 0x7F800000), (0xC2AE8000, 0x008B923C), (0xC2AE8001, 0x00000000),
        (0xC2C80000, 0x00000000), (0x42C80000, 0x7F800000), (0x7FC00000, 0x7FC00000),
        (0x7F800000, 0x7F800000), (0xFF800000, 0x00000000),
    ]
    static let goldenExp10: [(UInt32, UInt32)] = [
        (0x00000000, 0x3F800000), (0x80000000, 0x3F800000), (0x3F800000, 0x41200000),
        (0xBF800000, 0x3DCCCCCD), (0x40000000, 0x42C80000), (0xC0000000, 0x3C23D70A),
        (0x3D4CCCCD, 0x3F8F9E4D), (0xBD4CCCCD, 0x3F642905), (0x3D99999A, 0x3F9820D7),
        (0x3F99999A, 0x417D953B), (0xBF99999A, 0x3D813855), (0xC0C00000, 0x358637BD),
        (0x40C00000, 0x49742400), (0x3E9A209B, 0x40000000), (0x42180000, 0x7E967699),
        (0x421A0000, 0x7F6DE741), (0x421A209B, 0x7F800000), (0xC2178000, 0x00913527),
        (0xC2178001, 0x00000000), (0xC2200000, 0x00000000), (0x42200000, 0x7F800000),
        (0x7FC00000, 0x7FC00000), (0x7F800000, 0x7F800000), (0xFF800000, 0x00000000),
    ]
    static let goldenLog10: [(UInt32, UInt32)] = [
        (0x3F800000, 0x00000000), (0x41200000, 0x3F800000), (0x42C80000, 0x40000000),
        (0x3DCCCCCD, 0xBF800000), (0x358637BD, 0xC0C00000), (0x40000000, 0x3E9A209B),
        (0x3F000000, 0xBE9A209B), (0x3F3504F3, 0xBE1A209B), (0x3F3504F4, 0xBE1A2099),
        (0x3FB504F3, 0x3E1A209A), (0x3F800001, 0x335E5BD8), (0x3F7FFFFF, 0xB2DE5BD9),
        (0x41000000, 0x3F6730E8), (0x00800000, 0xC217B818), (0x00000001, 0xC23369F4),
        (0x00400000, 0xC218EC59), (0x7F7FFFFF, 0x421A209B), (0x00000000, 0xFF800000),
        (0x80000000, 0xFF800000), (0xBF800000, 0x7FC00000), (0x7FC00000, 0x7FC00000),
        (0x7F800000, 0x7F800000), (0xFF800000, 0x7FC00000),
    ]

    @Test func goldenExpExp10Log10() {
        let sets: [(String, [Float], [(UInt32, UInt32)], (Float) -> Float)] = [
            ("EXP", Self.expInputs, Self.goldenExp, gdsp_portable_exp_wide),
            ("EXP10", Self.exp10Inputs, Self.goldenExp10, gdsp_portable_exp10),
            ("LOG10", Self.log10Inputs, Self.goldenLog10, gdsp_portable_log10),
        ]
        for (name, xs, golden, f) in sets {
            if ProcessInfo.processInfo.environment["GROOVY_PORTABLE_GOLDEN"] == "1" {
                for x in xs { print("GOLDEN\(name) (\(Self.hex(x.bitPattern)), \(Self.hex(f(x).bitPattern))),") }
            }
            #expect(golden.count == xs.count, "\(name) golden count")
            for (i, g) in golden.enumerated() where i < xs.count {
                #expect(g.0 == xs[i].bitPattern, "golden \(name) input \(i)")
                let x = Float(bitPattern: g.0)
                #expect(f(x).bitPattern == g.1, "\(name)(\(x))")
            }
        }
    }

    /// Every `step`-th float bit pattern in `range` against the double
    /// reference, in ulps of the float result.
    static func maxUlpBits(_ f: (Float) -> Float, _ ref: (Double) -> Double, _ range: ClosedRange<Float>,
                           step: UInt32) -> (ulp: Double, at: Float) {
        var worst = 0.0
        var at: Float = 0
        var b = range.lowerBound.bitPattern
        while b <= range.upperBound.bitPattern {
            let x = Float(bitPattern: b)
            let u = ulpError(f(x), ref(Double(x)))
            if u > worst { worst = u; at = x }
            b &+= step
        }
        return (worst, at)
    }

    @Test func accuracyExpExp10Log10() {
        // exp: the coefficient arguments (small and negative) and the whole
        // domain.
        let e = Self.maxUlp(gdsp_portable_exp_wide, Foundation.exp, -1...1, count: 200_001)
        let eWide = Self.maxUlp(gdsp_portable_exp_wide, Foundation.exp, -87.25...88.7, count: 400_001)
        let eTiny = Self.maxUlpBits({ gdsp_portable_exp_wide(-$0) }, { Foundation.exp(-$0) }, 1e-12...1, step: 499)
        // 10^x: the dB range of the dynamics (-120...+24 dB is -6...1.2)
        // and the whole domain.
        let t = Self.maxUlp(gdsp_portable_exp10, { Foundation.pow(10, $0) }, -6...3, count: 200_001)
        let tWide = Self.maxUlp(gdsp_portable_exp10, { Foundation.pow(10, $0) }, -37.875...38.5, count: 400_001)
        // log10: the envelope range (1e-6 up to the Limiter's 8) densely,
        // and every 9973rd float from the smallest subnormal up.
        let l = Self.maxUlpBits(gdsp_portable_log10, Foundation.log10, 1e-6...10, step: 61)
        let lWide = Self.maxUlpBits(gdsp_portable_log10, Foundation.log10,
                                    Float.leastNonzeroMagnitude...Float.greatestFiniteMagnitude, step: 9973)
        print("PORTABLEMATH exp max \(e.ulp) ulp at \(e.at), wide \(eWide.ulp) at \(eWide.at), tiny \(eTiny.ulp) at "
            + "\(eTiny.at); exp10 \(t.ulp) at \(t.at), wide \(tWide.ulp) at \(tWide.at); log10 \(l.ulp) at \(l.at), "
            + "wide \(lWide.ulp) at \(lWide.at)")
        for v in [e.ulp, eWide.ulp, eTiny.ulp, t.ulp, tWide.ulp, l.ulp, lWide.ulp] { #expect(v <= Self.ulpBar) }
    }

    @Test func specialsExpExp10Log10() {
        let nan = Float(bitPattern: 0x7FC0_1234)
        for f in [gdsp_portable_exp_wide, gdsp_portable_exp10, gdsp_portable_log10] as [(Float) -> Float] {
            #expect(f(nan).bitPattern == nan.bitPattern)
        }
        for f in [gdsp_portable_exp_wide, gdsp_portable_exp10] as [(Float) -> Float] {
            #expect(f(0) == 1)
            #expect(f(-0.0) == 1)
            #expect(f(.infinity) == .infinity)
            #expect(f(-.infinity).bitPattern == Float(0).bitPattern)
            #expect(f(1e30) == .infinity)
            #expect(f(-1e30).bitPattern == Float(0).bitPattern)
        }
        // No subnormal comes out: the smallest results are normal, then 0.
        #expect(gdsp_portable_exp_wide(-87.25) >= .leastNormalMagnitude)
        #expect(gdsp_portable_exp_wide(Float(-87.25).nextDown).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_exp10(-37.875) >= .leastNormalMagnitude)
        #expect(gdsp_portable_exp10(Float(-37.875).nextDown).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_exp_wide(88.72).isFinite)
        #expect(gdsp_portable_exp10(38.5).isFinite)
        // Whole powers of ten are exact where a float holds them.
        for n in 0...10 {
            #expect(gdsp_portable_exp10(Float(n)) == Float(Foundation.pow(10.0, Double(n))), "10^\(n)")
        }
        #expect(gdsp_portable_log10(1).bitPattern == Float(0).bitPattern)
        for n in 0...10 {
            #expect(gdsp_portable_log10(Float(Foundation.pow(10.0, Double(n)))) == Float(n), "log10(10^\(n))")
        }
        #expect(gdsp_portable_log10(0) == -.infinity)
        #expect(gdsp_portable_log10(-0.0) == -.infinity)
        #expect(gdsp_portable_log10(-1).bitPattern == Float(bitPattern: 0x7FC0_0000).bitPattern)
        #expect(gdsp_portable_log10(-.infinity).bitPattern == Float(bitPattern: 0x7FC0_0000).bitPattern)
        #expect(gdsp_portable_log10(.infinity) == .infinity)
        // The dynamics' round trip: 20 log10(x) then 10^(dB / 20) comes back
        // within 8 ulps over the envelope range.
        var worst: Float = 0
        var rng = SplitMix64(seed: 0xDB10)
        for _ in 0..<50_000 {
            let x = Float.random(in: 1e-6...8, using: &rng)
            let back = gdsp_portable_exp10(20 * gdsp_portable_log10(x) / 20)
            worst = max(worst, abs(back - x) / x.ulp)
        }
        #expect(worst <= 8, "round trip off by \(worst) ulp")
    }

    // MARK: pow and log (portable libm follow-up, Task 2)

    static let nanF = Float(bitPattern: 0x7FC0_0000)

    /// The pow table: the specials, the sites' shapes (Modal's
    /// `pow(damping, idx)` with its `pow(0, 0)`, the knob curves, the
    /// Euclidean and Per-Band integer exponents) and the range edges.
    static let powInputs: [(Float, Float)] = [
        (0, 0), (0, 3), (0, -1), (1, nanF), (nanF, 0), (2, 0.5), (0.85, 15), (0.3, 0.8), (1.2, 0.25), (0.01, 0.25),
        (1e-6, 30), (1000, -30), (-2, 3), (-2, 0.5), (.infinity, -1), (0.5, .infinity),
    ]
    /// The log table: the filter's Hz range (`kMinHz` = 20, the 0.49 x
    /// 192 kHz top), the subnormal and FLT_MAX ends and the specials.
    static let logInputs: [Float] = [
        1, 20, 1000, 21609, 20, 0.49 * 192_000, .leastNonzeroMagnitude, .greatestFiniteMagnitude, 0, -1, .infinity,
        nanF,
    ]

    /// (x bits, y bits, pow bits), recorded as `goldenTrig` (2026-12-16).
    static let goldenPow: [(UInt32, UInt32, UInt32)] = [
        (0x00000000, 0x00000000, 0x3F800000), (0x00000000, 0x40400000, 0x00000000),
        (0x00000000, 0xBF800000, 0x7F800000), (0x3F800000, 0x7FC00000, 0x3F800000),
        (0x7FC00000, 0x00000000, 0x3F800000), (0x40000000, 0x3F000000, 0x3FB504F3),
        (0x3F59999A, 0x41700000, 0x3DB2E6CA), (0x3E99999A, 0x3F4CCCCD, 0x3EC36B49),
        (0x3F99999A, 0x3E800000, 0x3F85F824), (0x3C23D70A, 0x3E800000, 0x3EA1E89B),
        (0x358637BD, 0x41F00000, 0x00000000), (0x447A0000, 0xC1F00000, 0x00000000),
        (0xC0000000, 0x40400000, 0xC1000000), (0xC0000000, 0x3F000000, 0x7FC00000),
        (0x7F800000, 0xBF800000, 0x00000000), (0x3F000000, 0x7F800000, 0x00000000),
    ]
    /// (input bits, log bits), recorded likewise.
    static let goldenLog: [(UInt32, UInt32)] = [
        (0x3F800000, 0x00000000), (0x41A00000, 0x403FBA14), (0x447A0000, 0x40DD0C55),
        (0x46A8D200, 0x411FB1A0), (0x41A00000, 0x403FBA14), (0x47B7C000, 0x41373AFC),
        (0x00000001, 0xC2CE8ED0), (0x7F7FFFFF, 0x42B17218), (0x00000000, 0xFF800000),
        (0xBF800000, 0x7FC00000), (0x7F800000, 0x7F800000), (0x7FC00000, 0x7FC00000),
    ]

    @Test func goldenPowLog() {
        if ProcessInfo.processInfo.environment["GROOVY_PORTABLE_GOLDEN"] == "1" {
            for (x, y) in Self.powInputs {
                print("GOLDENPOW (\(Self.hex(x.bitPattern)), \(Self.hex(y.bitPattern)), "
                    + "\(Self.hex(gdsp_portable_pow(x, y).bitPattern))),")
            }
            for x in Self.logInputs {
                print("GOLDENLOG (\(Self.hex(x.bitPattern)), \(Self.hex(gdsp_portable_log(x).bitPattern))),")
            }
        }
        #expect(Self.goldenPow.count == Self.powInputs.count, "pow golden count")
        for (i, g) in Self.goldenPow.enumerated() where i < Self.powInputs.count {
            #expect(g.0 == Self.powInputs[i].0.bitPattern && g.1 == Self.powInputs[i].1.bitPattern,
                    "golden pow input \(i)")
            let x = Float(bitPattern: g.0)
            let y = Float(bitPattern: g.1)
            #expect(gdsp_portable_pow(x, y).bitPattern == g.2, "pow(\(x), \(y))")
        }
        #expect(Self.goldenLog.count == Self.logInputs.count, "log golden count")
        for (i, g) in Self.goldenLog.enumerated() where i < Self.logInputs.count {
            #expect(g.0 == Self.logInputs[i].bitPattern, "golden log input \(i)")
            let x = Float(bitPattern: g.0)
            #expect(gdsp_portable_log(x).bitPattern == g.1, "log(\(x))")
        }
    }

    /// The largest pow error over the pairs, against double libm, in ulps
    /// of the float result; only pairs whose result is a normal float
    /// (R-5: the edges are in `specialsPowLog`).
    static func maxUlpPow(_ pairs: [(Float, Float)]) -> (ulp: Double, at: (Float, Float), points: Int) {
        var worst = 0.0
        var at: (Float, Float) = (0, 0)
        var points = 0
        for (x, y) in pairs {
            let r = Foundation.pow(Double(x), Double(y))
            let rf = Float(r)
            guard rf.isFinite, rf == 0 || abs(rf) >= .leastNormalMagnitude else { continue }
            points += 1
            let u = ulpError(gdsp_portable_pow(x, y), r)
            if u > worst { worst = u; at = (x, y) }
        }
        return (worst, at, points)
    }

    @Test func accuracyPowLog() {
        func logSpaced(_ a: Double, _ b: Double, _ n: Int) -> [Float] {
            (0..<n).map { Float(Foundation.exp(Foundation.log(a) + (Foundation.log(b) - Foundation.log(a))
                                               * Double($0) / Double(n - 1))) }
        }
        func linear(_ a: Double, _ b: Double, _ n: Int) -> [Float] {
            (0..<n).map { Float(a + (b - a) * Double($0) / Double(n - 1)) }
        }
        let xs = logSpaced(1e-6, 1e3, 501)
        let ys = linear(-30, 30, 401)
        let grid = Self.maxUlpPow(xs.flatMap { x in ys.map { (x, $0) } })
        // The sites: knob curves (y = 0.8 over [0, 1] in steps of 1/4096),
        // integer exponents 0...16 (Modal, Euclidean, Per-Band), Valve's
        // fourth root over [0.01, 2].
        let unit = (0...4096).map { Float($0) / 4096 }
        let curve = Self.maxUlpPow(unit.map { ($0, 0.8) })
        let ints = Self.maxUlpPow(unit.flatMap { x in (0...16).map { (x, Float($0)) } })
        let root = Self.maxUlpPow(linear(0.01, 2, 100_001).map { ($0, 0.25) })
        // log: 200,001 log-spaced points over the whole float range
        // (subnormals included) and 100,001 over the filter's Hz range.
        var lWorst = 0.0
        var lAt: Float = 0
        for x in logSpaced(Double(Float.leastNonzeroMagnitude), Double(Float.greatestFiniteMagnitude), 200_001)
            + logSpaced(10, 96_000, 100_001) where x > 0 && x.isFinite {
            let u = Self.ulpError(gdsp_portable_log(x), Foundation.log(Double(x)))
            if u > lWorst { lWorst = u; lAt = x }
        }
        print("PORTABLEMATH pow grid \(grid.ulp) ulp at \(grid.at) (\(grid.points) points), curve \(curve.ulp) at "
            + "\(curve.at), integer y \(ints.ulp) at \(ints.at) (\(ints.points) points), fourth root \(root.ulp) at "
            + "\(root.at); log \(lWorst) at \(lAt)")
        for v in [grid.ulp, curve.ulp, ints.ulp, root.ulp, lWorst] { #expect(v <= Self.ulpBar) }
        #expect(grid.points > 100_000)
        #expect(curve.points > 0 && ints.points > 0 && root.points > 0, "a site grid swept no point")
    }

    @Test func specialsPowLog() {
        let nan = Float(bitPattern: 0x7FC0_1234)
        let pow = gdsp_portable_pow
        for x in [0, -0.0, 1, -3, .infinity, nan] as [Float] {
            #expect(pow(x, 0) == 1, "pow(\(x), 0)")
            #expect(pow(x, -0.0) == 1, "pow(\(x), -0)")
        }
        for y in [nan, .infinity, -7] as [Float] { #expect(pow(1, y) == 1, "pow(1, \(y))") }
        // pow(x, 1) is x bit for bit (the knob ends).
        var rng = SplitMix64(seed: 0x90F1)
        for _ in 0..<10_000 {
            var x: Float
            repeat { x = Float(bitPattern: UInt32(truncatingIfNeeded: rng.next())) } while !x.isNormal
            #expect(pow(x, 1).bitPattern == x.bitPattern, "pow(\(x), 1)")
        }
        // The underflow and overflow edges: for x = 1e-6 and 1e3, the last
        // y with a normal (finite) result, and the next float, whose result
        // is 0 (+inf). Double libm rounds to the same side.
        func lastIn(_ x: Float, from y0: Float, step: (Float) -> Float, _ inRange: (Float) -> Bool) -> Float {
            var y = y0
            precondition(inRange(pow(x, y)))
            while inRange(pow(x, step(y))) { y = step(y) }
            return y
        }
        let normal: (Float) -> Bool = { $0 >= .leastNormalMagnitude }
        let finite: (Float) -> Bool = { $0.isFinite }
        let edges: [(Float, Float, (Float) -> Float, Bool)] = [
            (1e-6, 6.2, { $0.nextUp }, true), (1e-6, -6.3, { $0.nextDown }, false),
            (1e3, -12.6, { $0.nextDown }, true), (1e3, 12.7, { $0.nextUp }, false),
        ]
        for (x, y0, step, underflow) in edges {
            let inRange = underflow ? normal : finite
            let y = lastIn(x, from: y0, step: step, inRange)
            let ref = Float(Foundation.pow(Double(x), Double(y)))
            let refNext = Float(Foundation.pow(Double(x), Double(step(y))))
            #expect(inRange(ref) && !inRange(refNext), "edge pow(\(x), \(y)): libm \(ref), next \(refNext)")
            #expect(Self.ulpError(pow(x, y), Foundation.pow(Double(x), Double(y))) <= Self.ulpBar)
            let next = pow(x, step(y))
            #expect(next.bitPattern == (underflow ? Float(0) : .infinity).bitPattern,
                    "pow(\(x), \(step(y))) = \(next)")
            print("PORTABLEMATH pow edge x \(x): last y \(y) (\(Self.hex(y.bitPattern))) -> \(pow(x, y))")
        }
        // Zeros.
        #expect(pow(0, 2).bitPattern == Float(0).bitPattern)
        #expect(pow(-0.0, 2).bitPattern == Float(0).bitPattern)
        #expect(pow(0, 3).bitPattern == Float(0).bitPattern)
        #expect(pow(-0.0, 3).bitPattern == Float(-0.0).bitPattern)
        #expect(pow(-0.0, 0.5).bitPattern == Float(0).bitPattern)
        #expect(pow(0, -1) == .infinity)
        #expect(pow(-0.0, -2) == .infinity)
        #expect(pow(-0.0, -3) == -.infinity)
        // Negative bases: the sign by y's parity times pow(|x|, y); a
        // non-integer y gives the quiet NaN.
        for _ in 0..<5_000 {
            let x = Float.random(in: 0.01...100, using: &rng)
            let n = Int.random(in: -20...20, using: &rng)
            let sign: Float = n % 2 == 0 ? 1 : -1
            #expect(pow(-x, Float(n)).bitPattern == (sign * pow(x, Float(n))).bitPattern, "pow(-\(x), \(n))")
        }
        #expect(pow(-2, 0.5).bitPattern == 0x7FC0_0000)
        #expect(pow(-0.3, 0.8).bitPattern == 0x7FC0_0000)
        #expect(pow(-1, .infinity) == 1)
        #expect(pow(-1, -.infinity) == 1)
        // C99: -inf with a non-integer y is not NaN (as -0 is not).
        #expect(pow(-.infinity, 0.5) == .infinity)
        #expect(pow(-.infinity, 3) == -.infinity)
        // NaN otherwise returns the NaN argument.
        #expect(pow(nan, 2).bitPattern == nan.bitPattern)
        #expect(pow(2, nan).bitPattern == nan.bitPattern)
        // Infinities.
        #expect(pow(.infinity, -1).bitPattern == Float(0).bitPattern)
        #expect(pow(.infinity, 0.5) == .infinity)
        #expect(pow(0.5, .infinity).bitPattern == Float(0).bitPattern)
        #expect(pow(0.5, -.infinity) == .infinity)
        #expect(pow(2, .infinity) == .infinity)
        #expect(pow(2, -.infinity).bitPattern == Float(0).bitPattern)

        // log.
        #expect(gdsp_portable_log(nan).bitPattern == nan.bitPattern)
        #expect(gdsp_portable_log(0) == -.infinity)
        #expect(gdsp_portable_log(-0.0) == -.infinity)
        #expect(gdsp_portable_log(-1).bitPattern == 0x7FC0_0000)
        #expect(gdsp_portable_log(-.leastNonzeroMagnitude).bitPattern == 0x7FC0_0000)
        #expect(gdsp_portable_log(-.infinity).bitPattern == 0x7FC0_0000)
        #expect(gdsp_portable_log(.infinity) == .infinity)
        #expect(gdsp_portable_log(1).bitPattern == Float(0).bitPattern)
    }

    // MARK: specials

    @Test func specials() {
        let nan = Float(bitPattern: 0x7FC0_1234)
        #expect(gdsp_portable_sin(nan).bitPattern == nan.bitPattern)
        #expect(gdsp_portable_cos(nan).bitPattern == nan.bitPattern)
        #expect(gdsp_portable_exp2(nan).bitPattern == nan.bitPattern)
        #expect(gdsp_portable_sin(.infinity).isNaN)
        #expect(gdsp_portable_sin(-.infinity).isNaN)
        #expect(gdsp_portable_cos(.infinity).isNaN)
        #expect(gdsp_portable_cos(-.infinity).isNaN)

        #expect(gdsp_portable_sin(0).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_sin(-0.0).bitPattern == Float(-0.0).bitPattern)
        #expect(gdsp_portable_cos(0) == 1)
        #expect(gdsp_portable_cos(-0.0) == 1)
        // Tiny arguments come back as they are (sin x = x below 2^-12).
        for x in [Float.leastNonzeroMagnitude, .leastNormalMagnitude, 1e-20, 1e-6] {
            #expect(gdsp_portable_sin(x).bitPattern == x.bitPattern)
            #expect(gdsp_portable_sin(-x).bitPattern == (-x).bitPattern)
            #expect(gdsp_portable_cos(x) == 1)
        }
        // Odd and even, bit for bit.
        var rng = SplitMix64(seed: 0x51C0)
        for _ in 0..<20_000 {
            let x = Float.random(in: 0...2000, using: &rng)
            #expect(gdsp_portable_sin(-x).bitPattern == (-gdsp_portable_sin(x)).bitPattern)
            #expect(gdsp_portable_cos(-x).bitPattern == gdsp_portable_cos(x).bitPattern)
        }
        // Past the reduction's range: finite (ruling 8).
        for x in [Float(1_048_576), 3e7, 1e30, .greatestFiniteMagnitude] {
            #expect(gdsp_portable_sin(x).bitPattern == Float(0).bitPattern)
            #expect(gdsp_portable_sin(-x).bitPattern == Float(-0.0).bitPattern)
            #expect(gdsp_portable_cos(x) == 1)
            #expect(gdsp_portable_cos(-x) == 1)
        }

        #expect(gdsp_portable_exp2(-.infinity).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_exp2(.infinity) == .infinity)
        #expect(gdsp_portable_exp2(-126) == .leastNormalMagnitude)
        #expect(gdsp_portable_exp2(Float(-126).nextDown).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_exp2(128) == .infinity)
        #expect(gdsp_portable_exp2(Float(128).nextDown).isFinite)
        #expect(gdsp_portable_exp2(-1e30).bitPattern == Float(0).bitPattern)
        #expect(gdsp_portable_exp2(1e30) == .infinity)
        // Whole numbers are exact powers of two.
        for n in -126...127 {
            #expect(gdsp_portable_exp2(Float(n)).bitPattern == Float(sign: .plus, exponent: n, significand: 1).bitPattern)
        }
    }
}

private extension String {
    func leftPad(_ n: Int) -> String { String(repeating: "0", count: max(0, n - count)) + self }
}
