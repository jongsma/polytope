import Foundation
import Accelerate

func normalize(_ signal: inout [Float]) {
    var peak: Float = 0
    vDSP_maxmgv(signal, 1, &peak, vDSP_Length(signal.count))
    guard peak > 0.0001 else { return }
    var divisor = peak
    vDSP_vsdiv(signal, 1, &divisor, &signal, 1, vDSP_Length(signal.count))
}
