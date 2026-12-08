import SwiftUI

struct ChapterSheet: View {
    let chapters: [ComicLink]
    let currentID: String?
    let select: (ComicLink) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .trailing) {
                VStack(spacing: 7) {
                    Capsule().fill(.secondary).frame(width: 36, height: 5).accessibilityHidden(true)
                    Text("选章").font(.headline)
                }
                .padding(.top, 8).padding(.bottom, 12)
                .frame(maxWidth: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(coordinateSpace: .global).onEnded { drag in
                    let dy = drag.translation.height
                    guard abs(dy) > 24, abs(dy) > abs(drag.translation.width) else { return }
                    if dy > 0 && !expanded { dismiss() }
                    else { resize(dy < 0) }
                })
                .accessibilityAddTraits(.isHeader)
                .accessibilityAdjustableAction { resize($0 == .increment) }
                Button("完成") { dismiss() }.buttonStyle(.glass).padding(.trailing, 16)
            }
            Divider()
            ScrollViewReader { proxy in
                List(chapters) { chapter in
                    Button { select(chapter) } label: {
                        HStack {
                            Text(chapter.name).foregroundStyle(.primary)
                            Spacer()
                            if chapter.id == currentID {
                                Image(systemName: "checkmark").accessibilityLabel("当前章节")
                            }
                        }.contentShape(Rectangle())
                    }.id(chapter.id)
                }
                .onAppear { if let currentID { proxy.scrollTo(currentID, anchor: .center) } }
            }
        }
        .presentationDetents([expanded || heightClass == .compact ? .large : .medium])
        .presentationContentInteraction(.scrolls)
        .presentationDragIndicator(.hidden)
        .interactiveDismissDisabled()
    }

    private func resize(_ grow: Bool) {
        withAnimation(reduceMotion ? nil : .snappy) { expanded = grow }
    }
}
