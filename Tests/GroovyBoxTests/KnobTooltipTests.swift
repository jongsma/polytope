import Testing
@testable import GroovyBox

@Suite("KnobView tooltip")
@MainActor
struct KnobTooltipTests {
    @Test("Tooltip leads with the full name, then the help text")
    func nameThenHelp() {
        #expect(KnobView.tooltipText(label: "PULSE DECAY", help: "Amplitude decay across pulses (0.1-1)")
                == "PULSE DECAY\nAmplitude decay across pulses (0.1-1)")
    }

    @Test("No help text: tooltip is the full name alone")
    func nameOnly() {
        #expect(KnobView.tooltipText(label: "LEVEL", help: nil) == "LEVEL")
        #expect(KnobView.tooltipText(label: "LEVEL", help: "") == "LEVEL")
    }
}
