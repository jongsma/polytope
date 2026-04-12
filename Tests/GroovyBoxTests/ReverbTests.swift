import Foundation
import Testing
@testable import GroovyBox

@Suite("Reverb Tests")
struct ReverbTests {

    @Test("ReverbPrimes tables are non-empty")
    func primesTablesExist() {
        #expect(ReverbPrimes.fdnBaseLengths.count == 8)
        #expect(ReverbPrimes.diffusionCombLengths.count == 4)
        #expect(ReverbPrimes.diffusionAllpassLengths.count == 2)
        #expect(ReverbPrimes.springAllpassLengths.count == 3)
        #expect(ReverbPrimes.plateAllpassLengths.count == 8)
    }

    @Test("ReverbProcessor type 0 is passthrough")
    func processorPassthrough() {
        let proc = ReverbProcessor()
        var left: [Float] = [0.5, -0.3, 0.8]
        var right: [Float] = [0.2, -0.6, 0.4]
        let origL = left
        let origR = right
        proc.process(left: &left, right: &right, frameCount: 3, sampleRate: 44100)
        for i in 0..<3 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }
}
