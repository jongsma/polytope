import Foundation

protocol MasterBusEffect: AnyObject {
    var name: String { get }
    var bypass: Bool { get set }
    var defaultParams: [String: Double] { get }

    /// UI-thread entry point. Unpacks dict into typed stored fields.
    /// Default no-op allows effects to migrate one at a time.
    func updateParams(_ params: [String: Double])

    /// Audio-thread entry point. Reads typed fields directly.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)

    /// Legacy dict-based entry point. Default forwards to the new API
    /// via updateParams + new process. Removed in Phase 4.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
}

extension MasterBusEffect {
    func updateParams(_ params: [String: Double]) {}

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate,
                params: [:])
    }
}
