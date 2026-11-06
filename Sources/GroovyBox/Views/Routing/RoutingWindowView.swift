import SwiftUI

/// Top-level view of the LFO Routing window scene. NavigationSplitView
/// with a sidebar listing the four LFOs and the four trigger envelopes,
/// and a detail panel showing the selected source's full configuration.
/// The selection lives in `engine.modAssign.selected`, so the row-header
/// trigger tag can open the window on an envelope.
struct RoutingWindowView: View {
    @Bindable var engine: SequencerEngine

    private var selected: ModSource { engine.modAssign.selected }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<ModSource?>(
                get: { engine.modAssign.selected },
                set: { newValue in
                    if let s = newValue { engine.modAssign.selected = s }
                }
            )) {
                Section("LFOs") {
                    ForEach(0..<engine.lfos.count, id: \.self) { i in
                        LFOSidebarRow(index: i, lfo: engine.lfos[i])
                            .tag(ModSource.lfo(i))
                    }
                }
                Section("Envelopes") {
                    ForEach(0..<engine.envelopes.count, id: \.self) { i in
                        EnvelopeSidebarRow(index: i, envelope: engine.envelopes[i],
                                           patternView: engine.patternView)
                            .tag(ModSource.env(i))
                    }
                }
            }
            .frame(minWidth: 220)
        } detail: {
            Group {
                switch selected {
                case .lfo(let i):
                    LFODetailView(lfoIndex: i, lfo: engine.lfos[i], engine: engine)
                case .env(let i):
                    EnvelopeDetailView(envIndex: i, envelope: engine.envelopes[i], engine: engine)
                }
            }
            .navigationTitle(selected.title)
            .frame(minWidth: 560)
        }
        .cancelsAssignOnEscape(engine)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ManualHelpButton(anchor: .lfoRouting, framed: false)
            }
        }
    }
}
