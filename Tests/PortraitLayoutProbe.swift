import AppKit
import SwiftUI
let rose = Color.pink

struct Film: Identifiable {
    let id: Int
    let title: String
    var libraryKey: String { String(id) }
    var code: String { "Hanime1" }
}

@MainActor var frames: [String: CGRect] = [:]

extension View {
    func measured(_ name: String) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { rect in frames[name] = rect }
    }
}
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
struct PlayerLayoutProbe: View {
    let film: Film
    let episodes: [Film]
    let controlsHeight: CGFloat
    func selectEpisode(_ film: Film) {}
    var header: some View { Color.clear.frame(height: 44) }
    var screen: some View { Color.black }
    var controls: some View { Color.gray.frame(height:controlsHeight).measured("controls") }
    var body: some View {
        GeometryReader { geo in
                    VStack(spacing: 0) {
                        GeometryReader { viewport in
                            ScrollView {
                                portraitContent(videoHeight: min(geo.size.width * 9 / 16, geo.size.height * 0.46))
                                    .frame(minHeight: viewport.size.height, idealHeight: viewport.size.height,
                                           alignment: .topLeading)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                        controls.fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 8)
                    }
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity)
        }
        .coordinateSpace(name: "root")
    }
    private func portraitContent(videoHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header.fixedSize(horizontal: false, vertical: true)
            screen.frame(height: videoHeight).clipShape(.rect(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 5) {
                Text(film.code).font(.caption.monospaced().bold()).foregroundStyle(rose)
                Text(film.title).font(.headline).lineLimit(2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .measured("title").padding(.horizontal, 18).padding(.top, 14)
            EpisodePicker(episodes: episodes, current: film, height: nil, select: selectEpisode).measured("picker")
                .padding(.horizontal, 18).padding(.top, episodes.isEmpty ? 0 : 10)
        }
    }


}

@main
struct Check {
    struct Measurement {
        let title: CGRect
        let picker: CGRect
        let controls: CGRect
    }

    @MainActor static func measure(height: CGFloat, bar: CGFloat, longTitle: Bool = false, count: Int = 14) -> Measurement {
        frames = [:]
        let size = CGSize(width: 440, height: height)
        let episodes = (0..<count).map { Film(id:$0, title:"Episode \($0)") }
        let title = longTitle ? String(repeating:"A long episode title ", count:15) : "Episode"
        let view = PlayerLayoutProbe(film: Film(id:0, title:title), episodes:episodes, controlsHeight:bar)
        let host = NSHostingView(rootView:view)
        host.sizingOptions = []
        let window = NSWindow(contentRect:CGRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        window.contentView = host
        window.setContentSize(size)
        window.orderFront(nil)
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.045))
        }
        guard let titleBounds=frames["title"], let picker=frames["picker"], let controls=frames["controls"] else { fatalError("Missing geometry \(frames)") }
        print("Viewport \(height), count \(count), title \(titleBounds.height), picker \(picker.height), control height \(controls.height), gaps \(picker.minY-titleBounds.maxY), \(controls.minY-picker.maxY)")
        precondition(abs(picker.minY-titleBounds.maxY-10) < 1)
        precondition(abs(controls.minY-picker.maxY-12) < 1)
        precondition(abs(controls.height-bar) < 1 && abs(height-controls.maxY-8) < 1)
        window.close()
        return Measurement(title:titleBounds,picker:picker,controls:controls)
    }
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let usual=measure(height:844,bar:232)
        let long=measure(height:844,bar:232,longTitle:true)
        let largerBar=measure(height:844,bar:270)
        let small=measure(height:690,bar:232)
        let series=measure(height:844,bar:232,count:125)
        let short=measure(height:844,bar:232,count:2)
        precondition(usual.picker.height > 140)
        precondition(long.title.height > usual.title.height && abs(usual.picker.height-long.picker.height-(long.title.height-usual.title.height))<1)
        precondition(abs(usual.picker.height-largerBar.picker.height-38)<1)
        precondition(small.picker.height < usual.picker.height)
        precondition(abs(series.picker.height-usual.picker.height)<1 && abs(short.picker.height-usual.picker.height)<1)
        print("PASS native SwiftUI portrait layout measurements")
    }
}
