import Testing
import Foundation
@testable import GroovyBox

@Suite("Manual Context Help")
@MainActor
struct ManualContextHelpTests {

    @Test func eachAnchorOpensExpectedPage() {
        let expected: [ManualAnchor: String] = [
            .track: "track", .rhythm: "rhythm", .pitch: "pitch", .sound: "sound", .fx: "fx",
            .masterBus: "master-bus", .mixer: "mixer", .lfoRouting: "lfo-routing",
            .export: "export", .preferences: "preferences",
        ]
        #expect(expected.count == ManualAnchor.allCases.count)
        for anchor in ManualAnchor.allCases {
            let navigator = ManualNavigator()
            #expect(navigator.open(anchor.rawValue), "\(anchor) does not open")
            #expect(navigator.pageID == expected[anchor], "\(anchor) opens \(navigator.pageID)")
        }
    }

    @Test func editorAnchorFollowsPanel() {
        #expect(ManualAnchor.forEditor(tab: .sound, showingPitch: true, showingAlgorithm: false, fxShowsMaster: false) == .pitch)
        #expect(ManualAnchor.forEditor(tab: .track, showingPitch: false, showingAlgorithm: true, fxShowsMaster: false) == .rhythm)
        #expect(ManualAnchor.forEditor(tab: .track, showingPitch: false, showingAlgorithm: false, fxShowsMaster: false) == .track)
        #expect(ManualAnchor.forEditor(tab: .sound, showingPitch: false, showingAlgorithm: false, fxShowsMaster: false) == .sound)
        #expect(ManualAnchor.forEditor(tab: .fx, showingPitch: false, showingAlgorithm: false, fxShowsMaster: false) == .fx)
        #expect(ManualAnchor.forEditor(tab: .fx, showingPitch: false, showingAlgorithm: false, fxShowsMaster: true) == .masterBus)
        #expect(ManualAnchor.forEditor(tab: .sound, showingPitch: false, showingAlgorithm: false, fxShowsMaster: true) == .sound)
    }

    @Test func engineAnchorUsesEngineName() {
        #expect(ManualAnchors.engine(FM2OpEngine()) == "engine-fm2op")
        #expect(ManualAnchors.engine(VosimEngine()) == "engine-vosim")
    }

    @Test func chapterTitleIsPageTitle() {
        #expect(ManualAnchor.masterBus.chapterTitle == "Master bus")
        #expect(ManualAnchor.lfoRouting.chapterTitle == "LFO routing")
    }

    @Test func skeletonHasEverySlot() {
        let pageIDs = ["about", "getting-started", "grid", "patterns", "song", "track", "pitch", "rhythm", "sound", "fx",
                       "master-bus", "mixer", "lfo-routing", "export", "presets-sessions",
                       "preferences", "keyboard-shortcuts"]
        #expect(ManualBook.pages.filter { $0.part != .inDepth }.map(\.id) == pageIDs)
        let rhythmAnchors = ["rhythm-manual", "rhythm-euclidean", "rhythm-aksak", "rhythm-polyrhythm",
                             "rhythm-phase", "rhythm-golomb", "rhythm-drunk", "rhythm-fibonacci",
                             "rhythm-cellular"]
        let engineAnchors = SynthEngines.all.map(ManualAnchors.engine)
        #expect(engineAnchors.count == 14)
        for anchor in pageIDs + rhythmAnchors + engineAnchors {
            #expect(ManualBook.locate(anchor) != nil, "missing \(anchor)")
        }
        #expect(ManualBook.locate("engine-quindartone") == nil)
    }

    @Test func rhythmAnchorsCoverEveryMode() {
        let modes: [RhythmMode] = [
            .manual,
            .euclidean(EuclideanGenerator(k: 4, n: 16)),
            .aksak(AksakGenerator(groups: [2, 3], totalSteps: 16)),
            .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 5, n2: 16)),
            .phase(PhaseGenerator(source: [true, false], offset: 0)),
            .golomb(GolombGenerator(order: 4, totalSteps: 16)),
            .drunk(DrunkGenerator(density: 0.5, totalSteps: 16)),
            .fibonacci(FibonacciGenerator(totalSteps: 16)),
            .cellular(CellularGenerator(rule: 30, totalSteps: 16)),
        ]
        let anchors = modes.map(ManualAnchors.rhythm)
        #expect(Set(anchors).count == modes.count)
        for anchor in anchors {
            #expect(ManualBook.locate(anchor)?.pageID == "rhythm", "\(anchor) not on the rhythm page")
        }
    }
}
