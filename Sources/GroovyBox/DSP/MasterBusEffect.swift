import Foundation

protocol MasterBusEffect: AnyObject {
    var name: String { get }
    var bypass: Bool { get set }
    var defaultParams: [String: Double] { get }

    /// UI-thread: unpack dict into typed stored fields.
    func updateParams(_ params: [String: Double])

    /// Audio-thread: read typed fields directly.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)
}
