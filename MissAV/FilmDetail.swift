import SwiftUI

struct FilmDetail: View {
    let film: Film
    @EnvironmentObject private var library: FilmLibrary
    @State private var showingPlayer = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Color.clear.aspectRatio(16.0 / 9, contentMode: .fit)
                    .overlay { Cover(film: film) }
                    .clipped().clipShape(.rect(cornerRadius: 16))
                Text(film.title).font(.title2.bold()).textSelection(.enabled)
                HStack(spacing: 12) {
                    Text(film.code).font(.subheadline.monospaced().bold()).foregroundStyle(rose)
                    if let duration = film.duration { Label(duration, systemImage: "clock") }
                }.font(.subheadline).foregroundStyle(.secondary)
                if !film.group.isEmpty { Text(film.group).font(.subheadline).foregroundStyle(.secondary) }
                let resume = library.resumeTime(for: film)
                HStack {
                    Button {
                        showingPlayer = true
                    } label: {
                        Label(resume > 0 ? "从 \(PlayerPreferences.clock(resume)) 继续" : "播放影片", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent).controlSize(.large)
                    Button { library.toggle(film) } label: {
                        Image(systemName: library.contains(film) ? "heart.fill" : "heart")
                    }
                    .accessibilityLabel(library.contains(film) ? "取消收藏" : "收藏影片")
                    .buttonStyle(.glass).controlSize(.large)
                }
            }.padding(18).frame(maxWidth: 760)
        }
        .navigationTitle("影片详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .fullScreenCover(isPresented: $showingPlayer) { PlayerView(film: film).preferredColorScheme(.dark) }
    }
}
