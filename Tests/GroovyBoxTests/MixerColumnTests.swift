import SwiftUI
import Testing
@testable import GroovyBox

/// The mixer column's pure parts: the horizontal fader's x-to-gain map
/// and unity detent, its dB text, and the grid brush's gesture mask.
@Suite("Mixer column")
@MainActor
struct MixerColumnTests {

    @Test("the toolbar tooltip names the shortcut; the menu title swaps")
    func mixerTooltipNamesTheShortcut() {
        #expect(TransportToolbar.mixerTooltip(shown: true) == "Hide mixer (Cmd+Shift+M)")
        #expect(TransportToolbar.mixerTooltip(shown: false) == "Show mixer (Cmd+Shift+M)")
        #expect(PatternCommandTitles.showMixer == "Show Mixer")
        #expect(PatternCommandTitles.hideMixer == "Hide Mixer")
        #expect(PatternCommandTitles.mixerCommand(shown: false) == "Show Mixer")
        #expect(PatternCommandTitles.mixerCommand(shown: true) == "Hide Mixer")
    }

    @Test("no source names the removed standalone mixer window")
    func noMixerWindowRemains() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // GroovyBoxTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        let banned = [#"openWindow(id: "mixer")"#, #"id: "mixer""#, "MixerWindow",
                      "ChannelStrip", "MasterStrip", "VerticalFader"]
        var read = 0
        var found: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            // The manual page is called "mixer" too and stays.
            let text = try String(contentsOf: url, encoding: .utf8)
                .replacingOccurrences(of: #"ManualPage(id: "mixer""#, with: "")
            read += 1
            for name in banned where text.contains(name) {
                found.append("\(url.lastPathComponent): \(name)")
            }
        }
        #expect(read >= 100)
        #expect(found.isEmpty, "\(found.sorted().joined(separator: "; "))")
    }

    @Test("the fader maps x to gain and snaps to unity")
    func faderMapsAndSnaps() {
        let f = HorizontalFader.self
        #expect(f.value(forX: 0, width: 150, range: 0...1.5, unity: 1) == 0)
        #expect(f.value(forX: 150, width: 150, range: 0...1.5, unity: 1) == 1.5)
        #expect(f.value(forX: 200, width: 150, range: 0...1.5, unity: 1) == 1.5)
        #expect(f.value(forX: -20, width: 150, range: 0...1.5, unity: 1) == 0)
        #expect(f.value(forX: 101, width: 150, range: 0...1.5, unity: 1) == 1)    // 1.01, in the detent
        #expect(f.value(forX: 99, width: 150, range: 0...1.5, unity: 1) == 1)     // 0.99, in the detent
        #expect(f.value(forX: 103, width: 150, range: 0...1.5, unity: 1) == 1.03) // 0.03 off: outside
        #expect(f.value(forX: 75, width: 150, range: 0...1.5, unity: 1) == 0.75)
    }

    @Test("the detent's edges: 0.015 off snaps, 0.025 off does not")
    func detentEdges() {
        #expect(HorizontalFader.unityDetent == 0.02)
        let f = HorizontalFader.self
        #expect(f.value(forX: 101.5, width: 150, range: 0...1.5, unity: 1) == 1)  // 1.015
        #expect(f.value(forX: 98.5, width: 150, range: 0...1.5, unity: 1) == 1)   // 0.985
        let above = f.value(forX: 102.5, width: 150, range: 0...1.5, unity: 1)   // 1.025
        let below = f.value(forX: 97.5, width: 150, range: 0...1.5, unity: 1)    // 0.975
        #expect(abs(above - 1.025) < 1e-6)
        #expect(abs(below - 0.975) < 1e-6)
    }

    @Test("the dB text matches the old strip")
    func dbText() {
        #expect(HorizontalFader.dbLabel(0) == "-inf dB")
        #expect(HorizontalFader.dbLabel(1) == "+0.0 dB")
        #expect(HorizontalFader.dbLabel(1.5) == "+3.5 dB")
        #expect(HorizontalFader.dbLabel(0.5) == "-6.0 dB")
    }

    @Test("the brush steps aside only while an LFO assigns")
    func brushMask() {
        let lfo = ModulationAssignState()
        lfo.begin(.lfo(0))
        #expect(SequencerGrid.brushMask(lfo) == .subviews)
        let env = ModulationAssignState()
        env.begin(.env(0))
        #expect(SequencerGrid.brushMask(env) == .all)
        let picking = ModulationAssignState()
        picking.beginHitPicking(0)
        #expect(SequencerGrid.brushMask(picking) == .all)
        #expect(SequencerGrid.brushMask(ModulationAssignState()) == .all)
    }
}
