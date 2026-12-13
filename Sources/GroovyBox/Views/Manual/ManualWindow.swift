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
    /// The page view's visible height, the page's height (padding
    /// included) and the top of its last scroll target in the page, all
    /// measured. They size the trailing space under a page: just enough
    /// that a jump can bring the last target to the top, even on a page
    /// shorter than the window, and no more.
    @State private var visibleHeight: CGFloat = 0
    @State private var pageHeight: CGFloat = 0
    @State private var lastTargetTop: CGFloat = 0

    /// The page's coordinate space, for the last target's top.
    private nonisolated static let pageSpace = "manualPage"

    /// Index of the last block a jump can scroll to: a heading with its own
    /// `{#anchor}` or a section heading. Nil when the page has none.
    static func lastTargetIndex(_ page: ManualPage, sectionIDs: [Int: String]) -> Int? {
        page.blocks.indices.last { i in
            if sectionIDs[i] != nil { return true }
            if case .heading(_, _, let anchor?) = page.blocks[i] { return !anchor.isEmpty }
            return false
        }
    }

    /// The trailing space: what the last target lacks below it to reach
    /// the top of the visible area; 0 for a page without targets.
    static func trailingSpace(visible: CGFloat, page: CGFloat, lastTargetTop: CGFloat?) -> CGFloat {
        guard let lastTargetTop else { return 0 }
        return max(0, visible - (page - lastTargetTop))
    }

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
                    let lastTarget = Self.lastTargetIndex(page, sectionIDs: sectionIDs)
                    VStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(page.blocks.enumerated()), id: \.offset) { offset, block in
                                if offset == lastTarget {
                                    ManualBlockView(block: block, sectionID: sectionIDs[offset])
                                        .onGeometryChange(for: CGFloat.self) {
                                            $0.frame(in: .named(Self.pageSpace)).minY
                                        } action: { lastTargetTop = $0 }
                                } else {
                                    ManualBlockView(block: block, sectionID: sectionIDs[offset])
                                }
                            }
                        }
                        .frame(maxWidth: 680, alignment: .leading)
                        .padding(24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .coordinateSpace(.named(Self.pageSpace))
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
                        .id(page.id)
                        // Outside the measured page, so it never feeds back
                        // into the heights it is computed from.
                        Color.clear
                            .frame(height: Self.trailingSpace(
                                visible: visibleHeight, page: pageHeight,
                                lastTargetTop: lastTarget == nil ? nil : lastTargetTop))
                            .accessibilityHidden(true)
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visibleHeight = $0 }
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
