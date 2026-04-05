import Foundation

func normalize(_ signal: inout [Float]) {
    let peak = signal.map { abs($0) }.max() ?? 0
    guard peak > 0.0001 else { return }
    for i in 0..<signal.count { signal[i] /= peak }
}

func mixArrays(_ a: [Float], _ b: [Float], level: Float) -> [Float] {
    let count = min(a.count, b.count)
    var result = [Float](repeating: 0, count: max(a.count, b.count))
    for i in 0..<a.count { result[i] += a[i] }
    for i in 0..<count { result[i] += b[i] * level }
    if b.count > a.count {
        for i in a.count..<b.count { result[i] = b[i] * level }
    }
    return result
}

func addInPlace(_ target: inout [Float], _ source: [Float], level: Float = 1.0, offset: Int = 0) {
    let end = min(target.count, offset + source.count)
    for i in offset..<end {
        target[i] += source[i - offset] * level
    }
}

func ramp(from: Float, to: Float, count: Int) -> [Float] {
    guard count > 1 else { return [from] }
    let step = (to - from) / Float(count - 1)
    return (0..<count).map { from + step * Float($0) }
}
