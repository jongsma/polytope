import Foundation
import GroovyDSP

/// Owner of one C++ master unit (`GDSPMasterUnit`, FX to C++ item 4,
/// ruling 2): the stages of one `MasterBusChain` chain, built off the audio
/// thread from the effects' stage types at the chain's rate.
///
/// Held in `MasterBusChain.Config.unit` and carried forward by every edit
/// of the same chain, so the TripleBuffer release rule frees it on the
/// writer's (UI) thread when the writer overwrites its last slot. The bus
/// contract (`gdsp_master_bus_adopt` in `GroovyDSP.h`) holds because every
/// reader `acquire()` that returns a new slot is followed by the bus adopt
/// before the next process: the reader holds the successor's slot, and so
/// the bus its unit, before the writer can overwrite the slot that held
/// this one.
final class MasterChainUnit {
    let handle: OpaquePointer
    /// The stage types it was built from, in chain order.
    let types: [Int32]

    /// Setup only (allocates every stage's storage). At most
    /// `GDSP_MASTER_MAX_STAGES` stages (the rest are dropped by C++; the
    /// chain never publishes more).
    init(effects: [MasterBusEffect], sampleRate: Int) {
        let types = effects.map(\.stageType)
        // gdsp_master_unit_create never returns NULL (ruling 25).
        handle = types.withUnsafeBufferPointer {
            gdsp_master_unit_create($0.baseAddress, Int32(clamping: types.count), Int32(clamping: sampleRate))!
        }
        self.types = types
    }

    deinit { gdsp_master_unit_destroy(handle) }

    /// The unit's stage count (as C++ clamped it).
    var count: Int { Int(gdsp_master_unit_count(handle)) }

    /// The rate every stage renders at (as C++ clamped it).
    var sampleRate: Int { Int(gdsp_master_unit_rate(handle)) }

    /// The first stage of `type`'s gain reduction in dB, else 0.
    func gainReduction(type: Int32) -> Float {
        gdsp_master_unit_gain_reduction(handle, type)
    }

    /// Quiescent: stage `i`'s probe (zeros out of range).
    func probe(_ i: Int) -> GDSPMasterStageProbe {
        var p = GDSPMasterStageProbe()
        gdsp_master_unit_probe(handle, Int32(clamping: i), &p)
        return p
    }
}
