import SwiftUI

/// Top-level view of the LFO Routing window scene. NavigationSplitView
/// with a sidebar listing the 4 LFOs and a detail panel showing the
/// selected LFO's full configuration.
struct RoutingWindowView: View {
    @Bindable var engine: SequencerEngine
    @State private var selectedLFO: Int = 0

    var body: some View {
        NavigationSplitView {
            List(0..<4, id: \.self, selection: Binding(
                get: { selectedLFO },
                set: { newValue in
                    if let i = newValue { selectedLFO = i }
                }
            )) { i in
                LFOSidebarRow(
                    index: i,
                    lfo: engine.lfos[i],
                    isSelected: selectedLFO == i
                )
                .tag(i)
            }
            .navigationTitle("LFOs")
            .frame(minWidth: 220)
        } detail: {
            LFODetailView(
                lfoIndex: selectedLFO,
                lfo: engine.lfos[selectedLFO],
                engine: engine
            )
            .navigationTitle("LFO \(selectedLFO + 1)")
            .frame(minWidth: 480)
        }
        .frame(minWidth: 720, minHeight: 420)
    }
}
