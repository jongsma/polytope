import Foundation
import Accelerate

struct CircularBuffer {
    private var buffer: [Float]
    private(set) var writePos: Int = 0
    let capacity: Int

    init(capacity: Int) {
        self.capacity = max(1, capacity)
        self.buffer = [Float](repeating: 0, count: max(1, capacity))
    }

    mutating func write(_ value: Float) {
        buffer[writePos] = value
        writePos = (writePos + 1) % capacity
    }

    func read(offset: Int) -> Float {
        let idx = ((writePos - offset) % capacity + capacity) % capacity
        return buffer[idx]
    }

    func readLinear(offset: Float) -> Float {
        let idx0 = Int(offset)
        let frac = offset - Float(idx0)
        let s0 = read(offset: idx0)
        let s1 = read(offset: idx0 + 1)
        return s0 + (s1 - s0) * frac
    }

    mutating func clear() {
        buffer.withUnsafeMutableBufferPointer { buf in
            vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(capacity))
        }
        writePos = 0
    }
}
