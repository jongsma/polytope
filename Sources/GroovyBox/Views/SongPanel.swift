import AppKit
import SwiftUI

/// The SONG side panel, right of the grid while SONG is on (design "UI",
/// S14): a tracker-style row list (ROW PAT REP MUTE TIME), the row
/// buttons, LOOP and the song's total. Fixed width (`width`). The rows are
/// plain data (`SongRowModel`); every edit goes through the song edit API
/// on `PatternView`. The list is a keyboard owner of its own (S11,
/// `KeyboardNavigation.songListAction`): while it has focus the grid's
/// keys stand aside (`KeyboardNavigation.gridHandlesKeys`).
struct SongPanel: View {
    static let width: CGFloat = 300
    /// Column widths, shared by the header and the rows.
    static let numberWidth: CGFloat = 20
    static let patternWidth: CGFloat = 22
    static let repeatsWidth: CGFloat = 28
    static let muteLetterWidth: CGFloat = 11
    static let columnSpacing: CGFloat = 8

    let engine: SequencerEngine
    var listFocused: FocusState<Bool>.Binding
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pv = engine.patternView
        let pending = pv.pending
        let song = pending.song
        let stepSamples = SequencerPosition.stepSamples(bpm: pending.bpm)
        let names = Const.tracks.map { pv.displayName(for: $0) }
        let rows = SongRowModel.rows(song: song,
                                     masterLength: { pending.songMasterLength(ofPattern: $0) },
                                     stepSamples: stepSamples,
                                     playingRow: engine.playingSongRow,
                                     selected: pv.selectedSongRow,
                                     trackNames: names)
        let total = SongRowModel.total(song: song,
                                       masterLength: { pending.songMasterLength(ofPattern: $0) },
                                       stepSamples: stepSamples)
        let selectedIndex = rows.firstIndex { $0.isSelected }

        VStack(alignment: .leading, spacing: 8) {
            Text("SONG")
                .font(.mono(.caption, weight: .bold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            if rows.isEmpty {
                emptyState(pv)
            } else {
                header
                rowList(rows, names: names, pv: pv)
            }

            Divider()
            rowButtons(pv, count: rows.count, selectedIndex: selectedIndex)
            HStack(spacing: 8) {
                Button {
                    pv.setSongLoop(!song.loop)
                } label: {
                    pill("LOOP", active: song.loop)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Loop song")
                .accessibilityAddTraits(song.loop ? .isSelected : [])
                .tooltip(song.loop
                         ? "Loop is on: after the last row the song starts again at row 00 (L)"
                         : "Loop is off: the song stops after its last row (L)")
                Spacer(minLength: 8)
                Text("total \(total)")
                    .font(.mono(.caption))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Song length \(total)")
            }
        }
        .padding(12)
        .frame(width: Self.width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
        // The whole panel owns the song keys, so Return also adds the
        // first row of an empty song. The selected row's ring shows focus.
        .focusable(true)
        .focusEffectDisabled()
        .focused(listFocused)
        .onKeyPress(phases: [.down, .repeat]) { press in
            guard KeyboardNavigation.gridHandlesKeys(firstResponder: NSApp.keyWindow?.firstResponder),
                  !engine.modAssign.isPickingHits, !engine.modAssign.isAssigning,
                  let action = KeyboardNavigation.songListAction(key: press.key,
                                                                 characters: press.characters,
                                                                 modifiers: press.modifiers)
            else { return .ignored }
            KeyboardNavigation.perform(action, on: pv)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Song")
    }

    // MARK: - Parts

    private var header: some View {
        HStack(spacing: Self.columnSpacing) {
            Text("ROW").frame(width: Self.numberWidth, alignment: .leading)
            Text("PAT").frame(width: Self.patternWidth, alignment: .leading)
            Text("REP").frame(width: Self.repeatsWidth, alignment: .leading)
            Text("MUTE").frame(width: Self.muteLetterWidth * CGFloat(Const.tracks.count), alignment: .leading)
            Text("TIME")
            Spacer(minLength: 0)
        }
        .font(.mono(.caption2, weight: .bold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .accessibilityHidden(true)
    }

    private func emptyState(_ pv: PatternView) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No rows yet. Add a row to start the song.")
                .font(.mono(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add Row") {
                pv.insertSongRow()
                listFocused.wrappedValue = true
            }
            .font(.mono(.caption, weight: .semibold))
            .tooltip("Add a row (Return)")
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func rowList(_ rows: [SongRowModel], names: [String], pv: PatternView) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(rows, id: \.id) { row in
                        SongRowView(row: row, names: names, pv: pv,
                                    focused: listFocused.wrappedValue,
                                    onSelect: {
                                        pv.selectSongRow(row.id)
                                        listFocused.wrappedValue = true
                                    })
                        .id(row.id)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .onChange(of: engine.playingSongRow) { _, index in
                guard rows.indices.contains(index) else { return }
                scroll(proxy, to: rows[index].id)
            }
            .onChange(of: pv.selectedSongRow) { _, id in
                if let id { scroll(proxy, to: id) }
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to id: Int) {
        if reduceMotion {
            proxy.scrollTo(id)
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id) }
        }
    }

    private func rowButtons(_ pv: PatternView, count: Int, selectedIndex: Int?) -> some View {
        let full = count >= Const.songMaxRows
        return HStack(spacing: 10) {
            iconButton("plus", label: "Insert row", tip: "Insert a row after the selected one (Return)",
                       disabled: full) { pv.insertSongRow() }
            iconButton("plus.square.on.square", label: "Duplicate row", tip: "Duplicate the selected row (D)",
                       disabled: full || selectedIndex == nil) { pv.duplicateSongRow() }
            iconButton("trash", label: "Delete row", tip: "Delete the selected row (Delete)",
                       disabled: selectedIndex == nil) { pv.deleteSongRow() }
            iconButton("arrow.up", label: "Move row up", tip: "Move the selected row up (Option+Up)",
                       disabled: (selectedIndex ?? 0) == 0) { pv.moveSongRow(by: -1) }
            iconButton("arrow.down", label: "Move row down", tip: "Move the selected row down (Option+Down)",
                       disabled: selectedIndex.map { $0 >= count - 1 } ?? true) { pv.moveSongRow(by: 1) }
            Spacer(minLength: 0)
        }
    }

    private func iconButton(_ symbol: String, label: String, tip: String, disabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
        .accessibilityLabel(label)
        .tooltip(tip)
    }

    /// Selector pill (UI_GUIDELINES "Pill buttons"), small.
    private func pill(_ label: String, active: Bool) -> some View {
        Text(label)
            .font(.mono(.caption, weight: .bold))
            .foregroundStyle(active ? .black : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(active ? theme.accent : Color.primary.opacity(0.08)))
    }
}

/// One song row (`SongRowModel`): number, pattern and repeats menus, the
/// MUTE letters as buttons, the time. The playing row is tinted with the
/// transport green; the selected row carries a ring (`theme.accent` while
/// the list has focus, else `Color.primary` at 0.5).
struct SongRowView: View {
    let row: SongRowModel
    let names: [String]
    let pv: PatternView
    let focused: Bool
    let onSelect: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: SongPanel.columnSpacing) {
            Text(row.number)
                .frame(width: SongPanel.numberWidth, alignment: .leading)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Menu {
                ForEach(0..<Const.patternCount, id: \.self) { p in
                    Button(String(format: "%02d", p + 1)) {
                        onSelect()
                        pv.setSongRowPattern(p, id: row.id)
                    }
                }
            } label: {
                Text(row.pattern).frame(width: SongPanel.patternWidth, alignment: .leading)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Row \(row.number) pattern")
            .accessibilityValue(row.pattern)
            .tooltip("Pattern (Left / Right)")

            Menu {
                ForEach(1...Const.songMaxRepeats, id: \.self) { n in
                    Button("x\(n)") {
                        onSelect()
                        pv.setSongRowRepeats(n, id: row.id)
                    }
                }
            } label: {
                Text(row.repeats).frame(width: SongPanel.repeatsWidth, alignment: .leading)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Row \(row.number) repeats")
            .accessibilityValue(row.repeats)
            .tooltip("Repeats (- / =)")

            HStack(spacing: 0) {
                ForEach(Array(row.mutes.enumerated()), id: \.offset) { t, mute in
                    Button {
                        onSelect()
                        pv.toggleSongRowMute(track: t, id: row.id)
                    } label: {
                        Text(String(mute.letter))
                            .fontWeight(mute.muted ? .bold : .regular)
                            .foregroundStyle(mute.muted ? theme.destructive : Color.secondary.opacity(0.6))
                            .frame(width: SongPanel.muteLetterWidth)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mute \(t < names.count ? names[t] : "") in row \(row.number)")
                    .accessibilityValue(mute.muted ? "muted" : "plays")
                    .tooltip("Mute \(t < names.count ? names[t] : "") in this row (\(t + 1))")
                }
            }

            Text(row.time)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
        }
        .font(.mono(.caption))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 4)
            .fill(row.isPlaying ? theme.bass.opacity(0.3) : Color.clear))
        .overlay {
            if row.isSelected {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(focused ? theme.accent : Color.primary.opacity(0.5), lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(row.isSelected ? .isSelected : [])
        .accessibilityAction(named: "Select", onSelect)
    }
}
