import SwiftUI

struct EpisodePicker: View {
    let episodes: [Film]
    let current: Film
    let select: (Film) -> Void

    var body: some View {
        if episodes.contains(where: { $0.libraryKey != current.libraryKey }) {
            VStack(alignment: .leading, spacing: 8) {
                Text("选集").font(.headline).accessibilityAddTraits(.isHeader)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 8) {
                            ForEach(episodes) { episode in
                                let selected = episode.libraryKey == current.libraryKey
                                Button { select(episode) } label: {
                                    HStack(spacing: 6) {
                                        if selected { Image(systemName: "checkmark.circle.fill") }
                                        Text(episode.title).lineLimit(1).truncationMode(.middle)
                                    }
                                    .font(.subheadline.weight(selected ? .semibold : .regular))
                                    .padding(.horizontal, 12).frame(minHeight: 44)
                                    .frame(maxWidth: 260)
                                    .background(selected ? rose.opacity(0.2) : .secondary.opacity(0.12),
                                                in: .rect(cornerRadius: 9))
                                    .foregroundStyle(selected ? rose : .primary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(episode.title)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .id(episode.libraryKey)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: episodes.map(\.libraryKey), initial: true) { _, _ in
                        proxy.scrollTo(current.libraryKey, anchor: .center)
                    }
                }
            }
        }
    }
}
