import Testing
import GroovyDSP
@testable import GroovyBox

/// The master chain's descriptors (`MasterStage`, cleanup A ruling 13).
@Suite("MasterStage Tests")
struct MasterStageTests {

    @Test("Each Kind's raw value is its GDSP_MASTER_* stage id")
    func kindsAreTheCStageIds() {
        #expect(MasterStage.Kind.none.rawValue == Int32(GDSP_MASTER_NONE))
        #expect(MasterStage.Kind.compressor.rawValue == Int32(GDSP_MASTER_COMPRESSOR))
        #expect(MasterStage.Kind.tape.rawValue == Int32(GDSP_MASTER_TAPE))
        #expect(MasterStage.Kind.transformer.rawValue == Int32(GDSP_MASTER_TRANSFORMER))
        #expect(MasterStage.Kind.valve.rawValue == Int32(GDSP_MASTER_VALVE))
        #expect(MasterStage.Kind.console.rawValue == Int32(GDSP_MASTER_CONSOLE))
        #expect(MasterStage.Kind.limiter.rawValue == Int32(GDSP_MASTER_LIMITER))
        let factories: [(MasterStage, MasterStage.Kind)] = [
            (.compressor(), .compressor), (.tape(), .tape), (.transformer(), .transformer),
            (.valve(), .valve), (.console(), .console), (.limiter(), .limiter),
            (.passthrough(name: "P"), .none)
        ]
        for (stage, kind) in factories {
            #expect(stage.kind == kind)
            #expect(stage.stageType == kind.rawValue)
        }
        #expect(GDSP_MASTER_NONE == 0)
        #expect(Int(GDSP_MASTER_MAX_STAGES) == MasterBusChain.maxStages)
    }
}
