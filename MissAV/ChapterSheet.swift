import SwiftUI
import UIKit

struct ChapterSheet: View {
    let chapters: [ComicLink]
    let currentID: String?
    let select: (ComicLink) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .trailing) {
                Text("选章").font(.headline)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("chapterSheetHeader")
                    .accessibilityAdjustableAction { detent = $0 == .increment ? .large : .medium }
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
                .accessibilityIdentifier("chapterSheetList")
            }
        }
        .background(ChapterScrollBehavior().allowsHitTesting(false).accessibilityHidden(true))
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationContentInteraction(.scrolls)
        .presentationDragIndicator(.visible)
    }
}

// Keep list-edge swipes on the list. The sheet's own pan recognizer tracks the header and grabber.
private struct ChapterScrollBehavior: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            configureSheet()
        }

        func configureSheet() {
            var ancestor = parent
            while let controller = ancestor {
                if let sheet = controller.presentationController as? UISheetPresentationController {
                    sheet.prefersScrollingExpandsWhenScrolledToEdge = false
                    return
                }
                ancestor = controller.parent
            }
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.configureSheet() }
}
