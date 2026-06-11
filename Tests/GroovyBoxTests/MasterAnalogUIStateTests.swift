import Testing
@testable import GroovyBox

@Suite("MasterAnalogUIState")
struct MasterAnalogUIStateTests {

    @Test("defaults match the historical FXPanel @State defaults")
    func defaults() {
        let s = MasterAnalogUIState()
        #expect(s.tapeBypass && s.xformBypass && s.valveBypass && s.busBypass)
        #expect(s.tapeDrive == 1.5)
        #expect(s.tapeSatK == 1.2)
        #expect(s.tapeMix == 0.85)
        #expect(s.xformDrive == 1.8)
        #expect(s.xformHP == 30)
        #expect(s.valveDrive == 2.0)
        #expect(s.valveSagRel == 250)
        #expect(s.busSlew == 0.97)
        #expect(s.busChannels == 32)
        #expect(s.busAirFreq == 14000)
        #expect(s.busMix == 1.0)
    }

    @Test("toParams emits one entry per stored field")
    func paramsComplete() {
        let s = MasterAnalogUIState()
        let fieldCount = Mirror(reflecting: s).children.count
        #expect(s.toParams().count == fieldCount)  // 38
    }

    @Test("toParams encodes bypass flags as 0/1 and copies values")
    func paramsValues() {
        var s = MasterAnalogUIState()
        s.tapeBypass = false
        s.valveEven = 0.42
        let p = s.toParams()
        #expect(p["tape_bypass"] == 0)
        #expect(p["xform_bypass"] == 1)
        #expect(p["valve_bypass"] == 1)
        #expect(p["bus_bypass"] == 1)
        #expect(p["valve_even"] == 0.42)
        #expect(p["tape_drive"] == 1.5)
        #expect(p["xform_flux_leak"] == 0.001)
        #expect(p["bus_air_gain"] == 1.5)
    }
}
