import Foundation
import Accelerate

func normalize(_ signal: inout [Float]) {
    var peak: Float = 0
    vDSP_maxmgv(signal, 1, &peak, vDSP_Length(signal.count))
    guard peak > 0.0001 else { return }
    var divisor = peak
    vDSP_vsdiv(signal, 1, &divisor, &signal, 1, vDSP_Length(signal.count))
}

func mixArrays(_ a: [Float], _ b: [Float], level: Float) -> [Float] {
    let maxLen = max(a.count, b.count)
    var result = [Float](repeating: 0, count: maxLen)
    if !a.isEmpty {
        vDSP_mmov(a, &result, vDSP_Length(a.count), 1, vDSP_Length(a.count), vDSP_Length(a.count))
    }
    if !b.isEmpty {
        var lvl = level
        vDSP_vsma(b, 1, &lvl, result, 1, &result, 1, vDSP_Length(min(a.count, b.count)))
        if b.count > a.count {
            for i in a.count..<b.count { result[i] = b[i] * level }
        }
    }
    return result
}

func addInPlace(_ target: inout [Float], _ source: [Float], level: Float = 1.0, offset: Int = 0) {
    let end = min(target.count, offset + source.count)
    let count = end - offset
    guard count > 0 else { return }
    var lvl = level
    target.withUnsafeMutableBufferPointer { tBuf in
        source.withUnsafeBufferPointer { sBuf in
            vDSP_vsma(sBuf.baseAddress!, 1, &lvl,
                      tBuf.baseAddress! + offset, 1,
                      tBuf.baseAddress! + offset, 1,
                      vDSP_Length(count))
        }
    }
}

func ramp(from: Float, to: Float, count: Int) -> [Float] {
    guard count > 1 else { return [from] }
    var result = [Float](repeating: 0, count: count)
    ramp(into: &result, from: from, to: to, count: count)
    return result
}

func ramp(into output: inout [Float], from: Float, to: Float, count: Int) {
    guard count > 1 else {
        if !output.isEmpty { output[0] = from }
        return
    }
    var start = from
    var end = to
    vDSP_vgen(&start, &end, &output, 1, vDSP_Length(count))
}
