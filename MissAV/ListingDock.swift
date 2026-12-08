import SwiftUI

struct CatalogResultsScroll<Content: View>: View {
    @ObservedObject var catalog: Catalog
    var maxWidth: CGFloat = 1040
    @ViewBuilder let content: () -> Content
    var body: some View {
        ListingScroll(controls: catalog.controls, maxWidth: maxWidth, visiblePage: catalog.visiblePage,
                      sort: catalog.sort, jump: catalog.jump) {
            content()
            CatalogContinuation(catalog: catalog)
        }
    }
}

struct ListingScroll<Content: View>: View {
    let controls: ListingControls?
    var maxWidth: CGFloat = 1040
    let visiblePage: ([URL]) -> Int
    let sort: (CatalogLink) -> Void
    let jump: (Int) -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var collapsed = false
    @State private var scrollStart: CGFloat?
    @State private var visibleIDs: [URL] = []
    @State private var showingJump = false
    @State private var pageInput = ""

    private var currentPage: Int { visiblePage(visibleIDs) }
    private func choicePicker(_ title: String, options: [CatalogLink], selected: String?) -> some View {
        let selection = Binding<URL?>(get: { options.first { $0.name == selected }?.url }, set: { url in
            if let option = options.first(where: { $0.url == url }) { sort(option) }
        })
        return Picker(title, selection: selection) {
            ForEach(options) { option in Text(option.name).tag(Optional(option.url)) }
        }.pickerStyle(.inline)
    }

    private var targetPage: Int? {
        guard let page = Int(pageInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              page > 0, page <= (controls?.lastPage ?? Int.max) else { return nil }
        return page
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                content()
            }
            .padding(18)
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
        }
        .onScrollTargetVisibilityChange(idType: URL.self, threshold: 0.01) { visibleIDs = $0 }
        .onScrollPhaseChange { _, phase, context in
            if phase == .interacting {
                scrollStart = max(0, context.geometry.contentOffset.y + context.geometry.contentInsets.top)
            } else if phase == .idle { scrollStart = nil }
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            max(0, geometry.contentOffset.y + geometry.contentInsets.top)
        } action: { _, offset in
            guard !collapsed, let start = scrollStart else { return }
            if offset < start { scrollStart = offset }
            else if offset - start > 24 {
                collapsed = true
                scrollStart = nil
            }
        }
        .overlay {
            if let controls, controls.hasSortOptions || controls.pageURL != nil {
                GeometryReader { bounds in
                    VStack(spacing: 0) {
                        if !collapsed, controls.hasSortOptions {
                            Menu {
                                if !controls.sorts.isEmpty {
                                    choicePicker("排序方式", options: controls.sorts, selected: controls.selectedSort)
                                }
                                if let periods = controls.periods, !periods.isEmpty {
                                    if !controls.sorts.isEmpty { Divider() }
                                    choicePicker("时间范围", options: periods, selected: controls.selectedPeriod)
                                }
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: "arrow.up.arrow.down")
                                    Text("排序").font(.caption2)
                                }
                                .frame(minWidth: 48, minHeight: 48).contentShape(.rect)
                            }
                            .accessibilityLabel("排序")
                            .accessibilityValue([controls.selectedSort, controls.selectedPeriod].compactMap { $0 }.joined(separator: "，"))
                            .transition(.opacity)
                        }
                        if collapsed || controls.pageURL != nil {
                            Button {
                                if collapsed { scrollStart = nil; collapsed = false }
                                else {
                                    pageInput = ""
                                    showingJump = true
                                }
                            } label: {
                                VStack(spacing: 2) {
                                    Text(verbatim: String(currentPage))
                                        .font(.subheadline.weight(.semibold).monospacedDigit())
                                        .minimumScaleFactor(0.6).lineLimit(1)
                                    if !collapsed { Text("跳页").font(.caption2) }
                                }
                                .frame(width: 44, height: 44).contentShape(.circle)
                            }
                            .accessibilityLabel(collapsed ? "展开列表工具" : "跳转页数")
                            .accessibilityValue("第 \(currentPage) 页")
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(collapsed ? 2 : 4)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .padding(.trailing, 10)
                    .padding(.bottom, collapsed ? 10 : max(10, bounds.size.height * 0.39))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: collapsed)
                }
            }
        }
        .alert("跳至页码", isPresented: $showingJump) {
            TextField("页码", text: $pageInput).keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("跳转") {
                if let targetPage { jump(targetPage) }
            }
            .disabled(targetPage == nil)
            .keyboardShortcut(.defaultAction)
        } message: {
            if let last = controls?.lastPage { Text("当前第 \(currentPage) 页，共 \(last) 页") }
            else { Text("当前第 \(currentPage) 页") }
        }
    }
}
