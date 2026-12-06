import SwiftUI

struct EpisodePicker: View {
    let episodes: [Film]
    let current: Film
    let height: CGFloat?
    let select: (Film) -> Void
    @ScaledMetric(relativeTo: .subheadline) private var columnWidth: CGFloat = 145

    init(episodes: [Film], current: Film, height: CGFloat? = 140, select: @escaping (Film) -> Void) {
        self.episodes = episodes
        self.current = current
        self.height = height
        self.select = select
    }

    var body: some View {
        let currentKey = current.libraryKey
        if episodes.contains(where: { $0.libraryKey != currentKey }) {
            VStack(alignment: .leading, spacing: 8) {
                Text("选集").font(.headline).accessibilityAddTraits(.isHeader)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: columnWidth), spacing: 8)], spacing: 8) {
                            ForEach(episodes) { episode in
                                episodeButton(episode, selected: episode.libraryKey == currentKey)
                            }
                        }
                        .padding(.trailing, 4)
                    }
                    .frame(minHeight: 44)
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: episodes.first { $0.libraryKey == currentKey }?.id, initial: true) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .center) }
                    }
                }
            }
            .frame(height: height, alignment: .topLeading)
        }
    }

    private func episodeButton(_ episode: Film, selected: Bool) -> some View {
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
