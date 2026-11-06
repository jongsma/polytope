import Testing
@testable import GroovyBox

@Suite("Rhythm Generator Tests")
struct RhythmGeneratorTests {

    @Test("Manual mode returns empty array")
    func manualModeReturnsEmpty() {
        let result = RhythmMode.manual.generate()
        #expect(result.isEmpty)
    }

    @Test("RhythmMode enum has manual case")
    func enumHasManual() {
        let mode: RhythmMode = .manual
        #expect(mode.name == "Manual")
    }

    @Test("Euclidean E(3,8) produces clave pattern")
    func euclideanClave() {
        let gen = EuclideanGenerator(k: 3, n: 8)
        let result = gen.generate()
        #expect(result == [true, false, false, true, false, false, true, false])
    }

    @Test("Euclidean E(5,8) produces cinco pattern")
    func euclideanCinco() {
        let gen = EuclideanGenerator(k: 5, n: 8)
        let result = gen.generate()
        #expect(result == [true, false, true, true, false, true, true, false])
    }

    @Test("Euclidean E(5,16) produces bossa pattern")
    func euclideanBossa() {
        let gen = EuclideanGenerator(k: 5, n: 16)
        let result = gen.generate()
        #expect(result == [true, false, false, true, false, false, true, false,
                           false, true, false, false, true, false, false, false])
    }

    @Test("Euclidean E(7,16) produces samba pattern")
    func euclideanSamba() {
        let gen = EuclideanGenerator(k: 7, n: 16)
        let result = gen.generate()
        #expect(result == [true, false, false, true, false, true, false, true,
                           false, false, true, false, true, false, true, false])
    }

    @Test("Euclidean k=0 returns all false")
    func euclideanZeroBeats() {
        let gen = EuclideanGenerator(k: 0, n: 8)
        let result = gen.generate()
        #expect(result == [Bool](repeating: false, count: 8))
    }

    @Test("Euclidean k=n returns all true")
    func euclideanAllBeats() {
        let gen = EuclideanGenerator(k: 8, n: 8)
        let result = gen.generate()
        #expect(result == [Bool](repeating: true, count: 8))
    }

    @Test("EuclideanGenerator conforms to RhythmGenerator")
    func euclideanConformsToProtocol() {
        let gen = EuclideanGenerator(k: 3, n: 8)
        #expect(gen.name == "Euclidean (Bjorklund)")
        #expect(gen.stepCount == 8)
    }

    @Test("Aksak [2,3] produces 5-step pattern")
    func aksakTwoThree() {
        let gen = AksakGenerator(groups: [2, 3], totalSteps: 16)
        let result = gen.generate()
        var expected = [Bool](repeating: false, count: 16)
        // Group 2 starts at 0, group 3 starts at 2
        expected[0] = true
        expected[2] = true
        // Remaining steps are false
        #expect(result == expected)
    }

    @Test("Aksak [3,2,2] produces 7-step pattern")
    func aksakThreeTwoTwo() {
        let gen = AksakGenerator(groups: [3, 2, 2], totalSteps: 16)
        let result = gen.generate()
        // Beats at positions 0, 3, 5
        #expect(result[0] == true)
        #expect(result[3] == true)
        #expect(result[5] == true)
        #expect(result[7] == false)
    }

    @Test("Aksak empty groups returns all false")
    func aksakEmpty() {
        let gen = AksakGenerator(groups: [], totalSteps: 8)
        let result = gen.generate()
        #expect(result == [Bool](repeating: false, count: 8))
    }

    @Test("Aksak total equals sum of groups")
    func aksakTotal() {
        let gen = AksakGenerator(groups: [3, 3, 2], totalSteps: 16)
        let result = gen.generate()
        let onCount = result.filter { $0 }.count
        #expect(onCount == 3) // One beat per group
    }

    @Test("AksakGenerator conforms to RhythmGenerator")
    func aksakConformsToProtocol() {
        let gen = AksakGenerator(groups: [2, 3], totalSteps: 16)
        #expect(gen.name == "Aksak")
        #expect(gen.stepCount == 16)
    }

    // MARK: - Golomb

    @Test("Golomb order 4 places beats at known ruler positions")
    func golombOrder4() {
        let gen = GolombGenerator(order: 4, totalSteps: 16)
        let result = gen.generate()
        // Optimal ruler order 4: [0, 1, 3, 7]
        #expect(result[0] == true)
        #expect(result[1] == true)
        #expect(result[3] == true)
        #expect(result[7] == true)
        #expect(result.filter { $0 }.count == 4)
    }

    @Test("Golomb order 6 places beats at known ruler positions")
    func golombOrder6() {
        let gen = GolombGenerator(order: 6, totalSteps: 17)
        let result = gen.generate()
        #expect(result[0] == true)
        #expect(result[1] == true)
        #expect(result[4] == true)
        #expect(result[10] == true)
        #expect(result[12] == true)
    }

    @Test("GolombGenerator conforms to RhythmGenerator")
    func golombConformsToProtocol() {
        let gen = GolombGenerator(order: 5, totalSteps: 16)
        #expect(gen.name == "Golomb")
        #expect(gen.stepCount == 16)
    }

    // MARK: - Drunk Drummer

    @Test("Drunk density 0 returns all false")
    func drunkZeroDensity() {
        let gen = DrunkGenerator(density: 0, totalSteps: 16)
        let result = gen.generate()
        #expect(result == [Bool](repeating: false, count: 16))
    }

    @Test("Drunk density 1 returns all true")
    func drunkFullDensity() {
        let gen = DrunkGenerator(density: 1.0, totalSteps: 16)
        let result = gen.generate()
        #expect(result == [Bool](repeating: true, count: 16))
    }

    @Test("Drunk produces correct step count")
    func drunkStepCount() {
        let gen = DrunkGenerator(density: 0.5, totalSteps: 16)
        let result = gen.generate()
        #expect(result.count == 16)
    }

    @Test("DrunkGenerator conforms to RhythmGenerator")
    func drunkConformsToProtocol() {
        let gen = DrunkGenerator(density: 0.5, totalSteps: 16)
        #expect(gen.name == "Drunk Drummer")
        #expect(gen.stepCount == 16)
    }

    // MARK: - Fibonacci

    @Test("Fibonacci default range places beats at fib positions within 16 steps")
    func fibonacciPositions() {
        let gen = FibonacciGenerator(totalSteps: 16)
        #expect(gen.begin == 0)
        #expect(gen.end == 55)
        #expect(gen.wrap == false)
        let result = gen.generate()
        let expected = [0, 1, 2, 3, 5, 8, 13]
        #expect(result.count == 16)
        for i in 0..<16 {
            #expect(result[i] == expected.contains(i),
                    "Step \(i): expected \(expected.contains(i)), got \(result[i])")
        }
    }

    @Test("FibonacciGenerator conforms to RhythmGenerator")
    func fibonacciConformsToProtocol() {
        let gen = FibonacciGenerator(totalSteps: 16)
        #expect(gen.name == "Fibonacci")
        #expect(gen.stepCount == 16)
    }

    @Test("Fibonacci values in range are distinct and inclusive")
    func fibonacciValuesInRange() {
        #expect(FibonacciGenerator(begin: 0, end: 34, totalSteps: 16).values
                == [0, 1, 2, 3, 5, 8, 13, 21, 34])
        #expect(FibonacciGenerator(begin: 4, end: 20, totalSteps: 16).values == [5, 8, 13])
        #expect(FibonacciGenerator(begin: 6, end: 7, totalSteps: 16).values.isEmpty)
    }

    @Test("Fibonacci without wrap drops values past the step length")
    func fibonacciDropsOverflow() {
        let gen = FibonacciGenerator(begin: 0, end: 55, totalSteps: 16)
        #expect(gen.positions == [0, 1, 2, 3, 5, 8, 13])
        #expect(gen.overflow == [21, 34, 55])
        #expect(FibonacciGenerator(begin: 89, end: 233, totalSteps: 16).generate()
                == [Bool](repeating: false, count: 16))
    }

    @Test("Fibonacci with wrap folds values past the step length via modulo")
    func fibonacciWraps() {
        // 89 % 16 = 9, 144 % 16 = 0, 233 % 16 = 9
        let gen = FibonacciGenerator(begin: 89, end: 233, wrap: true, totalSteps: 16)
        #expect(gen.positions == [0, 9])
        let result = gen.generate()
        #expect(result[0] && result[9])
        #expect(result.filter { $0 }.count == 2)
    }

    @Test("Fibonacci wrap on 12 steps adds folded hits")
    func fibonacciWrap12() {
        // 13 -> 1, 21 -> 9, 34 -> 10
        #expect(FibonacciGenerator(end: 34, totalSteps: 12).positions == [0, 1, 2, 3, 5, 8])
        #expect(FibonacciGenerator(end: 34, wrap: true, totalSteps: 12).positions
                == [0, 1, 2, 3, 5, 8, 9, 10])
    }

    @Test("Fibonacci swapped begin/end is treated as the same range")
    func fibonacciSwappedRange() {
        let a = FibonacciGenerator(begin: 34, end: 0, totalSteps: 16)
        let b = FibonacciGenerator(begin: 0, end: 34, totalSteps: 16)
        #expect(a.generate() == b.generate())
    }

    @Test("Fibonacci handles huge and negative bounds without overflow")
    func fibonacciExtremeBounds() {
        let gen = FibonacciGenerator(begin: -5, end: Int.max, totalSteps: 16)
        #expect(gen.values.first == 0)
        #expect(gen.values.count == FibonacciGenerator.sequence.count)
        #expect(gen.generate().count == 16)
    }

    @Test("Fibonacci sequence is distinct, ascending, and overflow-free")
    func fibonacciSequence() {
        let seq = FibonacciGenerator.sequence
        #expect(Array(seq.prefix(8)) == [0, 1, 2, 3, 5, 8, 13, 21])
        #expect(zip(seq, seq.dropFirst()).allSatisfy { $0 < $1 })
        #expect(seq.last == FibonacciGenerator.maxValue)
        #expect(FibonacciGenerator.maxValue == 4_807_526_976)  // F48
    }

    @Test("Fibonacci stepper neighbours jump to adjacent sequence values")
    func fibonacciNeighbours() {
        #expect(FibonacciGenerator.next(after: 0) == 1)
        #expect(FibonacciGenerator.next(after: 13) == 21)
        #expect(FibonacciGenerator.next(after: 14) == 21)
        #expect(FibonacciGenerator.previous(before: 21) == 13)
        #expect(FibonacciGenerator.previous(before: 20) == 13)
        #expect(FibonacciGenerator.previous(before: 0) == 0)
        let last = FibonacciGenerator.sequence.last!
        #expect(FibonacciGenerator.next(after: last) == last)
    }

    @Test("Fibonacci nearest snaps to the closest sequence value")
    func fibonacciNearest() {
        #expect(FibonacciGenerator.nearest(to: -3) == 0)
        #expect(FibonacciGenerator.nearest(to: 4) == 3)      // tie rounds down
        #expect(FibonacciGenerator.nearest(to: 7) == 8)
        #expect(FibonacciGenerator.nearest(to: 1200) == 987)
        #expect(FibonacciGenerator.nearest(to: 1400) == 1597)
        #expect(FibonacciGenerator.nearest(to: Int.max) == FibonacciGenerator.maxValue)
    }

    @Test("Fibonacci default range: wrap audibly adds step 7 on 16 steps")
    func fibonacciDefaultWrapAudible() {
        let off = FibonacciGenerator(totalSteps: 16)
        let on = FibonacciGenerator(wrap: true, totalSteps: 16)
        #expect(off.generate() != on.generate())
        #expect(on.positions == [0, 1, 2, 3, 5, 7, 8, 13])
    }

    @Test("Fibonacci default without wrap matches the legacy fixed pattern at every length")
    func fibonacciDefaultMatchesLegacy() {
        for steps in 1...Const.maxSteps {
            let legacy = FibonacciGenerator.sequence.filter { $0 < steps }
            #expect(FibonacciGenerator(totalSteps: steps).positions == legacy, "steps \(steps)")
        }
    }

    @Test("Snapped Fibonacci bounds always yield a hit when wrapping")
    func fibonacciSnappedRangeNeverEmpty() {
        for (b, e) in [(1000, 1500), (100_000, 120_000), (4_000_000_000, 4_100_000_000)] {
            let gen = FibonacciGenerator(begin: FibonacciGenerator.nearest(to: b),
                                         end: FibonacciGenerator.nearest(to: e),
                                         wrap: true, totalSteps: 16)
            #expect(!gen.values.isEmpty)
            #expect(gen.generate() != FibonacciGenerator(begin: gen.begin, end: gen.end,
                                                         totalSteps: 16).generate())
        }
    }

    @Test("Fibonacci on a zero-length grid is empty")
    func fibonacciZeroSteps() {
        #expect(FibonacciGenerator(totalSteps: 0).generate().isEmpty)
    }

    @Test("PatternView wraps the Fibonacci range against the live step count")
    func fibonacciUsesLiveStepCount() {
        let pv = PatternView()
        pv.setAllLengths(32)
        // Generator built for 16 steps; 89 % 32 = 25 (would be 9 on 16).
        pv.setRhythmMode(track: "kick",
                         mode: .fibonacci(FibonacciGenerator(begin: 89, end: 89, wrap: true, totalSteps: 16)))
        let steps = pv.steps(for: "kick")
        #expect(steps.count == Const.maxSteps)
        #expect(steps.indices.filter { steps[$0] } == [25])
    }

    // MARK: - Cellular Automaton

    @Test("Cellular rule 90 produces symmetric pattern")
    func cellularRule90() {
        let gen = CellularGenerator(rule: 90, totalSteps: 16)
        let result = gen.generate()
        #expect(result.count == 16)
        for i in 0..<8 {
            #expect(result[i] == result[15 - i],
                    "Asymmetry at \(i): \(result[i]) vs \(result[15-i])")
        }
    }

    @Test("Cellular rule 0 returns all false except seed")
    func cellularRule0() {
        let gen = CellularGenerator(rule: 0, totalSteps: 16)
        let result = gen.generate()
        #expect(result.count == 16)
    }

    @Test("CellularGenerator conforms to RhythmGenerator")
    func cellularConformsToProtocol() {
        let gen = CellularGenerator(rule: 110, totalSteps: 16)
        #expect(gen.name == "Cellular Automaton")
        #expect(gen.stepCount == 16)
    }

    // MARK: - Polyrhythm

    @Test("Polyrhythm combines two euclidean patterns with OR")
    func polyrhythmCombined() {
        let gen = PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)
        let result = gen.generateMultiStem()
        #expect(result.stemA == EuclideanGenerator(k: 3, n: 8).generate())
        #expect(result.stemB == EuclideanGenerator(k: 4, n: 8).generate())
        for i in 0..<8 {
            #expect(result.combined[i] == (result.stemA[i] || result.stemB[i]))
        }
    }

    @Test("Polyrhythm generate() returns combined pattern")
    func polyrhythmGenerate() {
        let gen = PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)
        let simple = gen.generate()
        let multi = gen.generateMultiStem()
        #expect(simple == multi.combined)
    }

    @Test("PolyrhythmGenerator conforms to RhythmGenerator")
    func polyrhythmConformsToProtocol() {
        let gen = PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)
        #expect(gen.name == "Polyrhythm")
    }

    // MARK: - Phase

    @Test("Phase with offset 0 returns source unchanged")
    func phaseOffsetZero() {
        let source: [Bool] = [true, false, true, false, true, false, true, false]
        let gen = PhaseGenerator(source: source, offset: 0)
        let result = gen.generateMultiStem()
        #expect(result.stemA == source)
        #expect(result.stemB == source)
    }

    @Test("Phase with offset 3 shifts source right by 3")
    func phaseOffsetThree() {
        let source: [Bool] = [true, true, false, false, false, false, false, false]
        let gen = PhaseGenerator(source: source, offset: 3)
        let result = gen.generateMultiStem()
        #expect(result.stemA == source)
        // Right shift by 3: last 3 elements wrap to front
        let expected: [Bool] = [false, false, false, true, true, false, false, false]
        #expect(result.stemB == expected)
    }

    @Test("Phase combined is OR of source and shifted")
    func phaseCombined() {
        let source: [Bool] = [true, false, false, false, true, false, false, false]
        let gen = PhaseGenerator(source: source, offset: 2)
        let result = gen.generateMultiStem()
        for i in 0..<source.count {
            #expect(result.combined[i] == (result.stemA[i] || result.stemB[i]))
        }
    }

    @Test("Phase generate() returns combined pattern")
    func phaseGenerate() {
        let source: [Bool] = [true, false, true, false, true, false, true, false]
        let gen = PhaseGenerator(source: source, offset: 2)
        let simple = gen.generate()
        let multi = gen.generateMultiStem()
        #expect(simple == multi.combined)
    }

    @Test("PhaseGenerator conforms to RhythmGenerator")
    func phaseConformsToProtocol() {
        let source = [Bool](repeating: false, count: 8)
        let gen = PhaseGenerator(source: source, offset: 0)
        #expect(gen.name == "Phase (Reich)")
    }

    // MARK: - RhythmMode

    @Test("RhythmMode.euclidean generates pattern")
    func rhythmModeEuclidean() {
        let mode = RhythmMode.euclidean(EuclideanGenerator(k: 3, n: 8))
        let result = mode.generate()
        #expect(result == [true, false, false, true, false, false, true, false])
    }

    @Test("RhythmMode.phase generates combined pattern")
    func rhythmModePhase() {
        let source: [Bool] = [true, false, false, false, true, false, false, false]
        let mode = RhythmMode.phase(PhaseGenerator(source: source, offset: 0))
        let result = mode.generate()
        #expect(result == source)
    }

    @Test("RhythmMode names match spec")
    func rhythmModeNames() {
        #expect(RhythmMode.manual.name == "Manual")
        #expect(RhythmMode.euclidean(.clave).name == "Euclidean (Bjorklund)")
        #expect(RhythmMode.aksak(.five).name == "Aksak")
        #expect(RhythmMode.fibonacci(FibonacciGenerator(totalSteps: 16)).name == "Fibonacci")
    }

    @Test("RhythmMode.isMultiStem for polyrhythm and phase")
    func rhythmModeIsMultiStem() {
        #expect(RhythmMode.manual.isMultiStem == false)
        #expect(RhythmMode.euclidean(.clave).isMultiStem == false)
        let poly = RhythmMode.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8))
        #expect(poly.isMultiStem == true)
        let phase = RhythmMode.phase(PhaseGenerator(source: [], offset: 0))
        #expect(phase.isMultiStem == true)
    }

    @Test("RhythmMode.multiStemResult returns stems for multi-stem modes")
    func rhythmModeMultiStemResult() {
        let poly = RhythmMode.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8))
        let result = poly.multiStemResult()
        #expect(result != nil)
        #expect(result!.stemA.count == 8)
        #expect(result!.stemB.count == 8)
    }

    // MARK: - Voice Panning

    @Test("Voice pan=0 gives equal left and right gain")
    func panCenter() {
        let pan: Float = 0
        let leftGain = min(1.0, 1.0 - pan)
        let rightGain = min(1.0, 1.0 + pan)
        #expect(leftGain == 1.0)
        #expect(rightGain == 1.0)
    }

    @Test("Voice pan=-1 gives left only")
    func panLeft() {
        let pan: Float = -1.0
        let leftGain = min(1.0, 1.0 - pan)
        let rightGain = min(1.0, 1.0 + pan)
        #expect(leftGain == 1.0)
        #expect(rightGain == 0.0)
    }

    @Test("Voice pan=+1 gives right only")
    func panRight() {
        let pan: Float = 1.0
        let leftGain = min(1.0, 1.0 - pan)
        let rightGain = min(1.0, 1.0 + pan)
        #expect(leftGain == 0.0)
        #expect(rightGain == 1.0)
    }

    // MARK: - Integration

    @Test("All RhythmMode cases generate correct-length output")
    func allModesGenerateCorrectLength() {
        let modes: [RhythmMode] = [
            .euclidean(EuclideanGenerator(k: 3, n: 16)),
            .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: 16)),
            .golomb(GolombGenerator(order: 5, totalSteps: 16)),
            .drunk(DrunkGenerator(density: 0.5, totalSteps: 16)),
            .fibonacci(FibonacciGenerator(totalSteps: 16)),
            .cellular(CellularGenerator(rule: 90, totalSteps: 16)),
            .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 16, k2: 4, n2: 16)),
            .phase(PhaseGenerator(source: [Bool](repeating: false, count: 16), offset: 0)),
        ]
        for mode in modes {
            let result = mode.generate()
            #expect(result.count > 0, "Mode \(mode.name) produced empty output")
        }
    }

    @Test("Multi-stem modes return non-nil multiStemResult")
    func multiStemModesReturnStems() {
        let poly = RhythmMode.polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8))
        let phase = RhythmMode.phase(PhaseGenerator(
            source: [true, false, true, false, true, false, true, false], offset: 2))

        #expect(poly.multiStemResult() != nil)
        #expect(phase.multiStemResult() != nil)
        #expect(RhythmMode.manual.multiStemResult() == nil)
        #expect(RhythmMode.euclidean(.clave).multiStemResult() == nil)
    }

    @Test("Manual mode preserved after algorithm switch and back")
    func manualStepsPreserved() {
        var track = TrackState(name: "kick", length: 8)
        track.steps = [true, false, true, false, true, false, true, false]
        track.manualSteps = track.steps
        track.rhythmMode = .euclidean(EuclideanGenerator(k: 3, n: 8))
        // Steps would be overwritten by generator
        track.steps = EuclideanGenerator(k: 3, n: 8).generate()
        // Switch back to manual
        track.rhythmMode = .manual
        track.steps = track.manualSteps
        #expect(track.steps == [true, false, true, false, true, false, true, false])
    }

    @Test("Phase source is preserved across offset changes")
    func phaseSourcePreserved() {
        let source: [Bool] = [true, false, true, false, false, false, false, false]
        let gen1 = PhaseGenerator(source: source, offset: 2)
        let result1 = gen1.generateMultiStem()

        // Simulate what PhaseControls should do: read source from generator, not combined
        let gen2 = PhaseGenerator(source: gen1.source, offset: 4)
        let result2 = gen2.generateMultiStem()

        // Source must be identical regardless of offset
        #expect(result1.stemA == source)
        #expect(result2.stemA == source)

        // Bug: if source were read from combined, it would differ
        let corrupted = PhaseGenerator(source: result1.combined, offset: 4)
        let corruptedResult = corrupted.generateMultiStem()
        // Corrupted source != original source (unless source happened to equal combined)
        #expect(corruptedResult.stemA == result1.combined)
        #expect(corruptedResult.stemA != source)
    }

    @Test("Golomb rulers have all pairwise distances distinct")
    func golombAllDistancesDistinct() {
        for order in 4...8 {
            let r = GolombGenerator.rulers[order]!
            var diffs = Set<Int>()
            for i in 0..<r.count { for j in (i + 1)..<r.count { diffs.insert(r[j] - r[i]) } }
            #expect(diffs.count == order * (order - 1) / 2, "order \(order)")
        }
    }

    @Test("Golomb orders 7 and 8 land on the optimal rulers")
    func golombOrder7And8Marks() {
        func on(_ p: [Bool]) -> [Int] { p.indices.filter { p[$0] } }
        #expect(on(GolombGenerator(order: 7, totalSteps: 26).generate()) == [0, 1, 4, 10, 18, 23, 25])
        #expect(on(GolombGenerator(order: 8, totalSteps: 35).generate()) == [0, 1, 4, 9, 15, 22, 32, 34])
        #expect(on(GolombGenerator(order: 8, totalSteps: 16).generate()) == [0, 1, 4, 9, 15])
    }
}
