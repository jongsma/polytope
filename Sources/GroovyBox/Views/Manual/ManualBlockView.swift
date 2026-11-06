import SwiftUI

/// Draws one manual block. Each block kind has its own element.
struct ManualBlockView: View {
    let block: ManualBlock
    /// The section id of a level-2 heading, used as its scroll id when it
    /// has no `{#anchor}` of its own (`ManualPage.sectionIDsByBlock`).
    var sectionID: String? = nil

    enum Element: Equatable, Hashable {
        case heading, paragraph, bulletList, numberedList, table, codeBlock
    }

    static func element(for block: ManualBlock) -> Element {
        switch block {
        case .heading: .heading
        case .paragraph: .paragraph
        case .bullets: .bulletList
        case .numbered: .numberedList
        case .table: .table
        case .code: .codeBlock
        }
    }

    var body: some View {
        switch Self.element(for: block) {
        case .heading: headingView
        case .paragraph: paragraphView
        case .bulletList: bulletListView
        case .numberedList: numberedListView
        case .table: tableView
        case .codeBlock: codeBlockView
        }
    }

    private static func text(_ markdown: String) -> some View {
        Text(ManualMarkdown.inline(markdown))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var headingView: some View {
        if case .heading(let level, let text, let anchor) = block {
            let font: Font = switch level {
            case 1: .mono(.title2, weight: .semibold)
            case 2: .mono(.title3, weight: .semibold)
            default: .mono(.headline)
            }
            let heading = Self.text(text)
                .font(font)
                .padding(.top, level == 1 ? 0 : 8)
                .accessibilityAddTraits(.isHeader)
            if let id = anchor ?? sectionID {
                heading.id(id)
            } else {
                heading
            }
        }
    }

    @ViewBuilder private var paragraphView: some View {
        if case .paragraph(let text) = block {
            Self.text(text).font(.mono(.body))
        }
    }

    @ViewBuilder private var bulletListView: some View {
        if case .bullets(let items) = block {
            list(items) { _ in "\u{2022}" }
        }
    }

    @ViewBuilder private var numberedListView: some View {
        if case .numbered(let items) = block {
            list(items) { "\($0 + 1)." }
        }
    }

    private func list(_ items: [String], marker: @escaping (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(marker(index)).foregroundStyle(.secondary)
                    Self.text(item)
                }
            }
        }
        .font(.mono(.body))
    }

    @ViewBuilder private var tableView: some View {
        if case .table(let header, let rows) = block {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { _, cell in
                        Self.text(cell).font(.mono(.body, weight: .semibold))
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Self.text(cell).font(.mono(.body))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var codeBlockView: some View {
        if case .code(let code) = block {
            ScrollView(.horizontal) {
                Text(code)
                    .font(.mono(.callout))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
        }
    }
}
