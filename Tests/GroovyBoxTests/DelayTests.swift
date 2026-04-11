import Foundation
import Testing
@testable import GroovyBox

@Suite("Delay Tests")
struct DelayTests {

    @Test("CircularBuffer write and read")
    func circularBufferBasic() {
        var buf = CircularBuffer(capacity: 4)
        buf.write(1.0)
        buf.write(2.0)
        buf.write(3.0)
        #expect(buf.read(offset: 1) == 3.0, "Most recent sample")
        #expect(buf.read(offset: 2) == 2.0)
        #expect(buf.read(offset: 3) == 1.0)
    }

    @Test("CircularBuffer wraps around")
    func circularBufferWrap() {
        var buf = CircularBuffer(capacity: 3)
        buf.write(1.0)
        buf.write(2.0)
        buf.write(3.0)
        buf.write(4.0)
        #expect(buf.read(offset: 1) == 4.0)
        #expect(buf.read(offset: 2) == 3.0)
        #expect(buf.read(offset: 3) == 2.0)
    }

    @Test("CircularBuffer linear interpolation")
    func circularBufferLinear() {
        var buf = CircularBuffer(capacity: 8)
        buf.write(0.0)
        buf.write(1.0)
        let val = buf.readLinear(offset: 1.5)
        #expect(abs(val - 0.5) < 0.001, "Midpoint interpolation")
    }

    @Test("CircularBuffer clear resets")
    func circularBufferClear() {
        var buf = CircularBuffer(capacity: 4)
        buf.write(1.0)
        buf.write(2.0)
        buf.clear()
        #expect(buf.read(offset: 1) == 0.0)
        #expect(buf.writePos == 0)
    }

    @Test("DelayProcessor type 0 is passthrough")
    func processorPassthrough() {
        let proc = DelayProcessor()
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
