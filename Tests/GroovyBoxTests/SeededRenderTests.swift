import Foundation
import Testing
@testable import GroovyBox

/// Every engine renders deterministically from a seed, and no test uses the
/// self-seeding `render(sampleCount:sampleRate:params:)`: that call draws a
/// random voice seed, so a level or threshold check on it flakes when the
/// dice land badly (the Clap flake).
@Suite("Seeded engine renders")
struct SeededRenderTests {
    /// The seed moved test calls use (seed 0 of track 0 in the C++ bank).
    static let testSeed: UInt32 = 0x5EED
    static var engines: [any SynthEngine] { SynthEngines.all + [QuindarTone()] }

    @Test("two renders with the same seed are identical, for every engine",
          arguments: engines.map(\.name))
    func sameSeedSameRender(name: String) throws {
        let e = try #require(Self.engines.first { $0.name == name })
        var p = e.defaultParams
        if e.isTonal { p["note_hz"] = 65.41 }
        let a = e.render(sampleCount: 22050, sampleRate: 44100, params: p, seed: Self.testSeed)
        let b = e.render(sampleCount: 22050, sampleRate: 44100, params: p, seed: Self.testSeed)
        #expect(a.map(\.magnitude).max() ?? 0 > 0.001, "\(name) is audible")
        #expect(a == b, "\(name)")
    }

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    @Test("no test calls the self-seeding render")
    func noUnseededRenderInTests() throws {
        let tests = Self.repoRoot.appendingPathComponent("Tests")
        let me = URL(fileURLWithPath: #filePath).standardizedFileURL.path
        let walker = try #require(FileManager.default.enumerator(at: tests, includingPropertiesForKeys: nil))
        var found: [String] = []
        var scanned = 0
        for case let url as URL in walker where url.pathExtension == "swift" {
            guard url.standardizedFileURL.path != me else { continue }
            let src = try String(contentsOf: url, encoding: .utf8)
            scanned += 1
            for line in Self.offenders(in: src) {
                found.append("\(url.lastPathComponent):\(line)")
            }
        }
        #expect(scanned > 50, "the guard scanned the test sources")
        #expect(found.isEmpty, "unseeded render calls: \(found.joined(separator: ", "))")
    }

    @Test("the guard catches a multi-line unseeded call")
    func guardCatchesMultilineCall() {
        let src = "let x = e.render(\n    sampleCount: 10,\n    sampleRate: 44100,\n    params: p)\nlet y = e.render(sampleCount: 1, sampleRate: 1, params: p, seed: 3)\nfunc render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] { [] }"
        #expect(Self.offenders(in: src).count == 1)
        // A nested seed: does not count; a commented-out call is ignored.
        #expect(Self.offenders(in: "e.render(sampleCount: 1, sampleRate: 1, params: f(seed: 2))").count == 1)
        #expect(Self.offenders(in: "// e.render(sampleCount: 1, sampleRate: 1, params: p)").isEmpty)
        #expect(Self.offenders(in: "/* e.render(sampleCount: 1,\n sampleRate: 1, params: p) */").isEmpty)
        // Whitespace between `render` and `(` does not hide a call.
        #expect(Self.offenders(in: "e.render (sampleCount: 1, sampleRate: 1, params: p)").count == 1)
        #expect(Self.offenders(in: "e.render\n    (sampleCount: 1, sampleRate: 1, params: p)").count == 1)
        #expect(Self.offenders(in: "e.render (sampleCount: 1, sampleRate: 1, params: p, seed: 2)").isEmpty)
        #expect(Self.offenders(in: "func render (sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] { [] }").isEmpty)
    }

    // MARK: - The scanner

    /// `source` with `//` and `/* */` comments blanked (newlines kept, so
    /// line numbers hold). String literals are copied through untouched,
    /// so a `//` inside one is not a comment.
    static func strippingComments(_ source: String) -> [UInt8] {
        let s = Array(source.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(s.count)
        var i = 0
        let quote = UInt8(ascii: "\""), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*")
        let nl = UInt8(ascii: "\n"), backslash = UInt8(ascii: "\\"), space = UInt8(ascii: " ")
        func at(_ k: Int) -> UInt8? { k < s.count ? s[k] : nil }
        while i < s.count {
            let c = s[i]
            if c == slash, at(i + 1) == slash {
                while i < s.count, s[i] != nl { out.append(space); i += 1 }
            } else if c == slash, at(i + 1) == star {
                var depth = 0
                repeat {
                    if s[i] == slash, at(i + 1) == star { depth += 1; out += [space, space]; i += 2; continue }
                    if s[i] == star, at(i + 1) == slash { depth -= 1; out += [space, space]; i += 2; continue }
                    out.append(s[i] == nl ? nl : space); i += 1
                } while i < s.count && depth > 0
            } else if c == quote {
                let triple = at(i + 1) == quote && at(i + 2) == quote
                let width = triple ? 3 : 1
                out += s[i..<(i + width)]; i += width
                while i < s.count {
                    if s[i] == backslash { out.append(s[i]); i += 1; if i < s.count { out.append(s[i]); i += 1 }; continue }
                    if s[i] == quote, !triple || (at(i + 1) == quote && at(i + 2) == quote) {
                        out += s[i..<(i + width)]; i += width; break
                    }
                    if !triple, s[i] == nl { break }
                    out.append(s[i]); i += 1
                }
            } else {
                out.append(c); i += 1
            }
        }
        return out
    }

    /// Every self-seeding engine render call in `source`: a `render(` whose
    /// argument list starts with `sampleCount:` and has no `seed:` label at
    /// its top level (a `seed:` inside a nested call does not count).
    /// Declarations (`func render(`) and comments are skipped. Each entry
    /// is the line number.
    static func offenders(in source: String) -> [String] {
        let s = strippingComments(source)
        let key = Array("render".utf8)
        let ident: (UInt8) -> Bool = { c in
            (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F
        }
        let isSpace: (UInt8) -> Bool = { $0 == 0x20 || $0 == 0x0A || $0 == 0x09 || $0 == 0x0D }
        func label(at start: Int) -> String {
            var k = start
            while k < s.count, isSpace(s[k]) { k += 1 }
            var j = k
            while j < s.count, ident(s[j]) { j += 1 }
            guard j > k else { return "" }
            var c = j
            while c < s.count, s[c] == 0x20 { c += 1 }
            guard c < s.count, s[c] == UInt8(ascii: ":") else { return "" }
            return String(decoding: s[k..<j], as: UTF8.self)
        }
        var result: [String] = []
        var i = 0
        while i + key.count <= s.count {
            guard s[i..<(i + key.count)].elementsEqual(key), i == 0 || !ident(s[i - 1]) else { i += 1; continue }
            // `render` then optional whitespace then `(` (`render (` counts too).
            var paren = i + key.count
            while paren < s.count, isSpace(s[paren]) { paren += 1 }
            guard paren < s.count, s[paren] == UInt8(ascii: "(") else { i += key.count; continue }
            // Skip a declaration: `func` as the previous word.
            var p = i - 1
            while p >= 0, isSpace(s[p]) { p -= 1 }
            var q = p
            while q >= 0, ident(s[q]) { q -= 1 }
            let previous = String(decoding: s[(q + 1)..<(p + 1)], as: UTF8.self)
            let open = paren + 1
            defer { i = open }
            guard previous != "func", label(at: open) == "sampleCount" else { continue }
            var depth = 0
            var seeded = false
            var k = open
            var inString = false
            while k < s.count {
                let c = s[k]
                if inString {
                    if c == UInt8(ascii: "\\") { k += 2; continue }
                    if c == UInt8(ascii: "\"") { inString = false }
                    k += 1; continue
                }
                switch c {
                case UInt8(ascii: "\""): inString = true
                case UInt8(ascii: "("), UInt8(ascii: "["), UInt8(ascii: "{"): depth += 1
                case UInt8(ascii: ")"), UInt8(ascii: "]"), UInt8(ascii: "}"):
                    depth -= 1
                case UInt8(ascii: ","):
                    if depth == 0, label(at: k + 1) == "seed" { seeded = true }
                default: break
                }
                if depth < 0 { break }
                k += 1
            }
            if !seeded {
                let line = s[0..<i].reduce(1) { $1 == 0x0A ? $0 + 1 : $0 }
                result.append("\(line)")
            }
        }
        return result
    }
}
