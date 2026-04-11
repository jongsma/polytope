import Foundation

protocol MasterBusEffect: AnyObject {
    var name: String { get }
    var bypass: Bool { get set }
    var defaultParams: [String: Double] { get }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
}
