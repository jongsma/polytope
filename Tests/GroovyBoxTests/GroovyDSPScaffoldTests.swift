import Testing
@testable import GroovyBox
import GroovyDSP

@Suite("GroovyDSP scaffold")
struct GroovyDSPScaffoldTests {
    @Test("C++ core links and answers")
    func links() {
        #expect(gdsp_abi_version() == 15)
    }

    @Test("allocation counter sees an allocation (positive control)")
    func allocCounterPositiveControl() {
        gdsp_alloc_counter_begin()
        let a = gdsp_debug_allocate_for_test(64)
        let n = gdsp_alloc_counter_end()
        #expect(a == 1)
        #expect(n >= 1)
    }
}
