import Testing
@testable import GroovyBox

@Suite("TrackFXUIState group equality")
struct TrackFXGroupEqualityTests {

    @Test("default states are equal in every group")
    func defaultsEqual() {
        let a = TrackFXUIState()
        let b = TrackFXUIState()
        #expect(a.fxGroupEquals(b))
        #expect(a.delayGroupEquals(b))
        #expect(a.reverbGroupEquals(b))
    }

    @Test("every Double field breaks exactly its own group")
    func doubleFieldsBreakOwnGroup() {
        let groups: [[any WritableKeyPath<TrackFXUIState, Double> & Sendable]] = [
            TrackFXUIState.fxGroupDoubles,
            TrackFXUIState.delayGroupDoubles,
            TrackFXUIState.reverbGroupDoubles,
        ]
        let base = TrackFXUIState()
        for (groupIndex, paths) in groups.enumerated() {
            for path in paths {
                var mutated = TrackFXUIState()
                mutated[keyPath: path] += 999
                #expect(mutated.fxGroupEquals(base) == (groupIndex != 0))
                #expect(mutated.delayGroupEquals(base) == (groupIndex != 1))
                #expect(mutated.reverbGroupEquals(base) == (groupIndex != 2))
            }
        }
    }

    @Test("every Bool field breaks exactly its own group")
    func boolFieldsBreakOwnGroup() {
        let groups: [[any WritableKeyPath<TrackFXUIState, Bool> & Sendable]] = [
            TrackFXUIState.fxGroupBools,
            TrackFXUIState.delayGroupBools,
        ]
        let base = TrackFXUIState()
        for (groupIndex, paths) in groups.enumerated() {
            for path in paths {
                var mutated = TrackFXUIState()
                mutated[keyPath: path].toggle()
                #expect(mutated.fxGroupEquals(base) == (groupIndex != 0))
                #expect(mutated.delayGroupEquals(base) == (groupIndex != 1))
                #expect(mutated.reverbGroupEquals(base))  // reverb has no Bools
            }
        }
    }

    @Test("group keypath lists cover every stored field exactly once")
    func groupsCoverAllFields() {
        var unique = Set<PartialKeyPath<TrackFXUIState>>()
        unique.formUnion(TrackFXUIState.fxGroupBools.map { $0 as PartialKeyPath<TrackFXUIState> })
        unique.formUnion(TrackFXUIState.fxGroupDoubles.map { $0 as PartialKeyPath<TrackFXUIState> })
        unique.formUnion(TrackFXUIState.delayGroupBools.map { $0 as PartialKeyPath<TrackFXUIState> })
        unique.formUnion(TrackFXUIState.delayGroupDoubles.map { $0 as PartialKeyPath<TrackFXUIState> })
        unique.formUnion(TrackFXUIState.reverbGroupDoubles.map { $0 as PartialKeyPath<TrackFXUIState> })
        let stored = Mirror(reflecting: TrackFXUIState()).children.count
        #expect(unique.count == stored)
    }
}
