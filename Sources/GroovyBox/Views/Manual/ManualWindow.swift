import SwiftUI

/// The Polytope manual: chapter list with search on the left, the page on
/// the right. Opened from Help > Polytope Manual and the "?" buttons. No
/// Close button: a Return-bound one would fight the search field.
struct ManualWindow: View {
    static let sceneID = "manual"
    static let title = "Polytope Manual"

    let navigator: ManualNavigator
    /// The last scroll request carried out, so a page shown again from the
    /// sidebar starts at its top instead of repeating an old request.
    @State private var handledToken: Int?

    var body: some View {
        @Bindable var navigator = navigator
        NavigationSplitView {
            sidebar
                .searchable(text: $navigator.query, placement: .sidebar, prompt: "Search the manual")
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            detail
        }
        .navigationTitle(navigator.page?.title ?? Self.title)
        .environment(\.openURL, OpenURLAction { url in
            ManualNavigator.anchor(from: url).map { navigator.open($0) ? .handled : .discarded }
                ?? .systemAction
        })
        .frame(minWidth: 640, minHeight: 420)
    }

    /// The selection bridged to the navigator (a chapter or a subchapter
    /// row); a nil selection is ignored so a page always stays shown.
    private var selection: Binding<String?> {
        Binding(
            get: { navigator.selectedRowID },
            set: { if let id = $0 { navigator.select(id) } }
        )
    }

    /// A chapter's disclosure state bridged to `expandedPageIDs`.
    private func isExpanded(_ pageID: String) -> Binding<Bool> {
        Binding(
            get: { navigator.expandedPageIDs.contains(pageID) },
            set: { open in
                if open { navigator.expandedPageIDs.insert(pageID) }
                else { navigator.expandedPageIDs.remove(pageID) }
            }
        )
    }

    private var isSearching: Bool {
        !navigator.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var sidebar: some View {
        List(selection: selection) {
            if isSearching {
                let results = ManualSearch.results(for: navigator.query, in: navigator.pages)
                if results.isEmpty {
                    Text("No pages match")
                        .font(.mono(.body))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(results) { row($0) }
                }
            } else {
                ForEach(ManualPart.allCases, id: \.self) { part in
                    let pages = navigator.pages.filter { $0.part == part }
                    if !pages.isEmpty {
                        Section {
                            ForEach(pages) { chapter($0) }
                        } header: {
                            Text(part.rawValue).font(.mono(.caption))
                        }
                    }
                }
            }
        }
    }

    /// A chapter row; a chapter with sections discloses them as
    /// subchapters, collapsed unless the user or a pick opened it.
    @ViewBuilder private func chapter(_ page: ManualPage) -> some View {
        if page.sections.isEmpty {
            row(page)
        } else {
            DisclosureGroup(isExpanded: isExpanded(page.id)) {
                ForEach(page.sections) { section in
                    Text(section.title)
                        .font(.mono(.body))
                        .tag(section.id)
                }
            } label: {
                row(page)
            }
            .tag(page.id)
        }
    }

    private func row(_ page: ManualPage) -> some View {
        Text(page.title)
            .font(.mono(.body))
            .tag(page.id)
    }

    private var detail: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if let page = navigator.page {
                    let sectionIDs = page.sectionIDsByBlock
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(page.blocks.enumerated()), id: \.offset) { offset, block in
                            ManualBlockView(block: block, sectionID: sectionIDs[offset])
                        }
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(page.id)
                }
            }
            .id(navigator.pageID)
            .onChange(of: navigator.scrollRequest) { _, request in
                scroll(proxy, to: request)
            }
            .onAppear {
                scroll(proxy, to: navigator.scrollRequest)
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to request: ManualScrollRequest?) {
        guard let request, request.token != handledToken else { return }
        handledToken = request.token
        // After the page change has laid out the new page.
        DispatchQueue.main.async {
            proxy.scrollTo(request.anchor, anchor: .top)
        }
    }
}
