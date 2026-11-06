import Foundation

/// Pure model behind the LFO binding row's grouped target menu: one
/// section per `ModTarget.Group`, delay / reverb split into one submenu
/// per type. Targets not playable on the binding's track right now are
/// listed with an "(inactive)" suffix so a binding can be prepared
/// before switching type. Unimplemented targets are hidden, and so is the
/// pan control the track cannot hear (A12): `pan` on a multi-stem track,
/// `panSpread` on a single-stem one. An existing binding on a hidden
/// target keeps its row and keeps working.
enum ModTargetMenuModel {
    struct Entry: Hashable {
        let target: ModTarget
        let title: String
        /// Engine param key for `.synth` entries; nil for FX entries.
        var param: String? = nil
        var isEnabled: Bool = true
    }

    /// The track engine's contribution to the Sound section.
    /// `params == nil` means the engine is not streamed.
    struct SoundMenu {
        let engineName: String
        let params: [(key: String, title: String)]?
    }

    struct Submenu {
        let title: String
        let entries: [Entry]
    }

    struct Section {
        let title: String
        let entries: [Entry]
        let submenus: [Submenu]
    }

    static func sections(for fx: TrackFXUIState,
                         sound: SoundMenu = SoundMenu(engineName: "", params: nil),
                         implemented: Set<ModTarget> = ModTarget.implemented,
                         multiStem: Bool = false) -> [Section] {
        let currentDelay = Int(fx.delayType)
        let currentReverb = Int(fx.reverbType)
        var result: [Section] = []
        for group in ModTarget.Group.allCases {
            let silent: ModTarget = multiStem ? .pan : .panSpread
            let targets = ModTarget.allCases.filter {
                $0.group == group && implemented.contains($0) && $0 != silent
            }
            guard !targets.isEmpty else { continue }
            switch group {
            case .sound:
                // Entries come from the track engine's params, not `ModTarget`.
                // An engine without Sound params offers no Sound section.
                guard let params = sound.params else { continue }
                let entries = params.map { Entry(target: .synth, title: $0.title, param: $0.key) }
                result.append(Section(title: group.displayName, entries: entries, submenus: []))
            case .delay:
                let subs = (1..<ModTarget.delayTypeNames.count).compactMap { type -> Submenu? in
                    let entries = targets.filter { $0.knob(delayType: type) != nil }.map { t in
                        let live = type == currentDelay && t.isActive(in: fx)
                        return Entry(target: t, title: live ? t.displayName : t.displayName + " (inactive)")
                    }
                    return entries.isEmpty ? nil : Submenu(title: ModTarget.delayTypeNames[type], entries: entries)
                }
                if !subs.isEmpty { result.append(Section(title: group.displayName, entries: [], submenus: subs)) }
            case .reverb:
                let subs = (1..<ModTarget.reverbTypeNames.count).compactMap { type -> Submenu? in
                    let entries = targets.filter { $0.knob(reverbType: type) != nil }.map { t in
                        let live = type == currentReverb
                        return Entry(target: t, title: live ? t.displayName : t.displayName + " (inactive)")
                    }
                    return entries.isEmpty ? nil : Submenu(title: ModTarget.reverbTypeNames[type], entries: entries)
                }
                if !subs.isEmpty { result.append(Section(title: group.displayName, entries: [], submenus: subs)) }
            default:
                let entries = targets.map { Entry(target: $0, title: $0.displayName) }
                result.append(Section(title: group.displayName, entries: entries, submenus: []))
            }
        }
        return result
    }
}
