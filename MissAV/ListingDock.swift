import SwiftUI

struct CatalogResultsScroll<Content: View>: View {
    @ObservedObject var catalog: Catalog
    var maxWidth: CGFloat = 1040
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var collapsed = false
    @State private var scrollStart: CGFloat?
    @State private var visibleIDs: [URL] = []
    @State private var showingJump = false

    private var currentPage: Int { catalog.visiblePage(for: visibleIDs) }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                content()
                CatalogContinuation(catalog: catalog)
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
            if let controls = catalog.controls, !controls.sorts.isEmpty || controls.pageURL != nil {
                GeometryReader { bounds in
                    VStack(spacing: 0) {
                        if !collapsed, !controls.sorts.isEmpty {
                            Menu {
                                ForEach(controls.sorts) { option in
                                    Button { catalog.sort(by: option) } label: {
                                        if option.name == controls.selectedSort { Label(option.name, systemImage: "checkmark") }
                                        else { Text(option.name) }
                                    }
                                }
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: "arrow.up.arrow.down")
                                    Text("排序").font(.caption2)
                                }
                                .frame(minWidth: 48, minHeight: 48).contentShape(.rect)
                            }
                            .accessibilityLabel("排序")
                            .accessibilityValue(controls.selectedSort ?? "")
                            .transition(.opacity)
                        }
                        if collapsed || controls.pageURL != nil {
                            Button {
                                if collapsed { scrollStart = nil; collapsed = false }
                                else { showingJump = true }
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
        .sheet(isPresented: $showingJump) {
            JumpToPage(current: currentPage, last: catalog.controls?.lastPage, jump: catalog.jump(to:))
        }
    }
}

private struct JumpToPage: View {
    let current: Int
    let last: Int?
    let jump: (Int) -> Void
    @State private var input = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private var page: Int? {
        guard let value = Int(input), value >= 1, value <= (last ?? Int.max) else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("输入页码", text: $input)
                        .keyboardType(.numberPad).focused($focused)
                        .onSubmit(submit)
                } footer: {
                    if let last { Text("当前第 \(current) 页，共 \(last) 页") }
                    else { Text("当前第 \(current) 页") }
                }
            }
            .navigationTitle("跳转页数").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("跳转", action: submit).disabled(page == nil) }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.height(204), .medium])
        .presentationDragIndicator(.visible)
    }

    private func submit() {
        guard let page else { return }
        dismiss()
        jump(page)
    }
}
