import Testing
@testable import GroovyBox

/// The envelope panel's controls: ATTACK CURVE leads (batch feedback 2).
@Suite("Envelope control order")
struct EnvelopeControlOrderTests {
    @Test("ATTACK CURVE is the first envelope control and carries that label")
    func attackCurveComesFirst() {
        #expect(EnvelopeKnobs.controls.first == .attackCurve)
        #expect(EnvelopeKnobs.controls.map(\.label) == ["ATTACK CURVE", "ATTACK", "DECAY", "SUSTAIN", "RELEASE", "GATE"])
    }
}
