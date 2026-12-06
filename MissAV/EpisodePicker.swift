import SwiftUI

struct EpisodePicker: View {
    let episodes: [Film]
    let current: Film
    let select: (Film) -> Void
    @ScaledMetric(relativeTo: .subheadline) private var columnWidth: CGFloat = 145
    @State private var expanded = false

    private let collapsedCount = 6

    init(episodes: [Film], current: Film, select: @escaping (Film) -> Void) {
        self.episodes = episodes
        self.current = current
        self.select = select
    }

    private var visibleEpisodes: ArraySlice<Film> {
        guard !expanded, episodes.count > collapsedCount else { return episodes[...] }
        let currentIndex = episodes.firstIndex { $0.libraryKey == current.libraryKey } ?? 0
        let start = min(currentIndex / collapsedCount * collapsedCount, episodes.count - collapsedCount)
        return episodes[start..<(start + collapsedCount)]
    }

    var body: some View {
        if episodes.contains(where: { $0.libraryKey != current.libraryKey }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("选集").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if episodes.count > collapsedCount {
                        Button {
                            expanded.toggle()
                        } label: {
                            Label(expanded ? "收起" : "展开全部 \(episodes.count) 集",
                                  systemImage: expanded ? "chevron.up" : "chevron.down")
                                .font(.subheadline).frame(minHeight: 44)
                        }.buttonStyle(.plain)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: columnWidth), spacing: 8)], spacing: 8) {
                    ForEach(visibleEpisodes) { episode in
                        let selected = episode.libraryKey == current.libraryKey
                        Button { select(episode) } label: {
                            HStack(spacing: 6) {
                                if selected { Image(systemName: "checkmark.circle.fill") }
                                Text(episode.title).lineLimit(2, reservesSpace: true)
                                    .truncationMode(.middle).multilineTextAlignment(.leading)
                            }
                            .font(.subheadline.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .foregroundStyle(selected ? rose : .primary)
                            .background(selected ? rose.opacity(0.2) : .secondary.opacity(0.12),
                                        in: .rect(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)
                        .disabled(selected)
                        .accessibilityLabel(episode.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
    }
}
