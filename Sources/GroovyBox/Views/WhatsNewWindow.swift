import SwiftUI

/// Release notes window: opened from Help > What's New in Polytope and,
/// once per new build, at launch (`WhatsNewPresenter.launchCheck`). Help
/// shows every build of the current minor version; the launch window shows
/// the unseen builds, with "Show all of 0.9" to expand to the Help view.
struct WhatsNewWindow: View {
    static let sceneID = "whats-new"
    static let title = "What's New in Polytope"

    let presenter: WhatsNewPresenter
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let selection = presenter.selection
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title)
                    .font(.mono(.title2, weight: .semibold))
                Text(selection.headline)
                    .font(.mono(.callout))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(selection.groups.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 12) {
                            if selection.showsGroupTitles {
                                Text(group.title)
                                    .font(.mono(.headline))
                            }
                            ForEach(Array(group.sections.enumerated()), id: \.offset) { _, section in
                                sectionView(section)
                            }
                        }
                    }
                    if let issues = selection.knownIssues {
                        sectionView(issues)
                    }
                    if let next = selection.comingNext {
                        sectionView(next)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }

            Divider()

            HStack {
                if let all = presenter.expanded, let series = all.series {
                    Button(WhatsNew.showAllTitle(series: series)) { presenter.showAll() }
                }
                Spacer()
                Button("Close") { dismissWindow(id: Self.sceneID) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .background(.regularMaterial)
        .frame(minWidth: 420, minHeight: 320)
    }

    private func sectionView(_ section: WhatsNewSection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.heading)
                .font(.mono(.subheadline, weight: .semibold))
            ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\u{2022}").foregroundStyle(.secondary)
                    Text(LocalizedStringKey(item))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.mono(.body))
            }
        }
    }
}
