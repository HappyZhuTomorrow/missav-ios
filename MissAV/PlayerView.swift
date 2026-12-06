import SwiftUI

struct PlayerView: View {
    @State private var current: Film
    @State private var episodes: [Film]
    let diagnosticHistory: [NativePlaybackTrace]

    init(film: Film, episodes: [Film], diagnosticHistory: [NativePlaybackTrace] = []) {
        _current = State(initialValue: film)
        _episodes = State(initialValue: episodes)
        self.diagnosticHistory = diagnosticHistory
    }

    var body: some View {
        EpisodePlayer(film: current, episodes: $episodes,
                      diagnosticHistory: diagnosticHistory.filter { $0.filmKey == current.libraryKey }) { episode in
            if current.libraryKey != episode.libraryKey { current = episode }
        }
        .id(current.libraryKey)
    }
}

private struct EpisodePlayer: View {
    let film: Film
    @Binding var episodes: [Film]
    let selectEpisode: (Film) -> Void
    @StateObject private var session: Playback
    @EnvironmentObject private var library: FilmLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("player.rate") private var rate = 1.0
    @AppStorage("player.volume") private var volume = 1.0
    @State private var immersive = false
    @State private var jumpOpen = false
    @State private var confirmingSite = false

    init(film: Film, episodes: Binding<[Film]>, diagnosticHistory: [NativePlaybackTrace],
         selectEpisode: @escaping (Film) -> Void) {
        self.film = film
        _episodes = episodes
        self.selectEpisode = selectEpisode
        _session = StateObject(wrappedValue: Playback(entry: film.url, readsEpisodes: true,
                                                       diagnosticHistory: diagnosticHistory))
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.14, green: 0.08, blue: 0.13),
                                    Color(red: 0.09, green: 0.065, blue: 0.105)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
            GeometryReader { geo in
                if geo.size.width > geo.size.height * 1.35 {
                    VStack(spacing: 6) {
                        header
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                screen.clipShape(.rect(cornerRadius: 13))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                EpisodePicker(episodes: episodes, current: film, select: selectEpisode)
                            }
                            ScrollView {
                                controls
                            }
                            .defaultScrollAnchor(.bottom, for: .alignment)
                            .frame(width: max(280, geo.size.width * 0.45))
                        }.padding(.horizontal, 10).padding(.bottom, 6)
                    }
                } else {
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
            }
        }
        .foregroundStyle(.white)
        .background { SystemFullscreen(player: session.player, isPresented: $immersive) }
        .onChange(of: immersive) { _, value in session.usingSystemControls = value }
        .onChange(of: session.mode) { _, mode in if case .error = mode { immersive = false; saveProgress() } }
        .modifier(PlaybackVerification(session: session, presented: $confirmingSite))
        .sheet(isPresented: $jumpOpen) {
            JumpToTimeSheet(timeline: session.timeline, seek: session.seek)
        }
        .onAppear { session.start(at: library.resumeTime(for: film), rate: rate, volume: volume) }
        .onChange(of: session.episodes) { _, list in
            // Keep the selected playlist if the next watch page advertises a different one.
            if !list.isEmpty, Set(episodes.map(\.libraryKey)).isSubset(of: list.map(\.libraryKey)) {
                episodes = list
            }
        }
        .onChange(of: rate) { _, value in session.setRate(value) }
        .onChange(of: volume) { _, value in session.setVolume(value) }
        .onChange(of: session.hasPlayed) { _, played in if played { saveProgress() } }
        .onChange(of: Int(session.timeline.elapsed / 15)) { _, _ in saveProgress() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { saveProgress() } }
        .onDisappear { saveProgress(); if !immersive { session.stop(afterVerification: confirmingSite) } }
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
            .padding(.horizontal, 18).padding(.top, 14)
            EpisodePicker(episodes: episodes, current: film, height: nil, select: selectEpisode)
                .padding(.horizontal, 18).padding(.top, episodes.isEmpty ? 0 : 10)
        }
    }

    private func saveProgress() {
        guard session.hasPlayed else { return }
        library.record(film, seconds: session.timeline.elapsed, duration: session.timeline.duration)
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 24, height: 30) }
                .accessibilityLabel("关闭播放器")
            Spacer()
            Button { immersive = true } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 24, height: 30)
            }
            .disabled(session.mode != .native)
            .accessibilityLabel("横屏全屏播放")
            Button { library.toggle(film) } label: {
                Image(systemName: library.contains(film) ? "heart.fill" : "heart").frame(width: 24, height: 30)
                    .foregroundStyle(library.contains(film) ? rose : .white)
            }
            .accessibilityLabel(library.contains(film) ? "取消收藏" : "收藏影片")
            Menu {
                if session.recordingDiagnostics {
                    Button("复制原生播放诊断", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = session.nativeDiagnosticReport
                    }
                }
                Button("跳至指定时间", systemImage: "clock") { jumpOpen = true }
                    .disabled(!session.timeline.canSeek || session.mode != .native)
                Button("重新载入影片", systemImage: "arrow.clockwise", action: session.reloadFilm)
            } label: { Image(systemName: "gearshape").frame(width: 24, height: 30) }
            .accessibilityLabel("播放选项")
        }
        .font(.headline).buttonStyle(.glass)
        .padding(.horizontal, 12).padding(.vertical, 5)
    }

    private var screen: some View {
        ZStack {
            Color.black
            switch session.mode {
            case .native:
                if !immersive { VideoLayer(player: session.player) }
            case .loading:
                ProgressView(session.status)
            case .error(let message):
                VStack(spacing: 12) {
                    Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if let recovery = session.siteRecovery {
                        Button(recovery == .verification ? "前往站点确认" : "在网页中播放") {
                            confirmingSite = true
                        }.buttonStyle(.glassProminent)
                    }
                    Button("重新载入影片", action: session.reloadFilm).buttonStyle(.glass)
                }.padding()
            }
        }
    }

    private var controls: some View {
        PlayerControls(session: session, rate: $rate, volume: $volume, showJump: { jumpOpen = true })
    }
}

struct PlaybackVerification: ViewModifier {
    @ObservedObject var session: Playback
    @Binding var presented: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: session.siteRecovery, initial: true) { _, recovery in
                presented = recovery == .verification
            }
            .sheet(isPresented: $presented, onDismiss: session.verificationSheetClosed) {
                NavigationStack {
                    SiteView(webView: session.webView)
                        .safeAreaInset(edge: .bottom) {
                            if session.siteRecovery == .webPlayback {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(session.handoffMessage ?? "影片开始播放后，可点右上角切回原生播放器。")
                                        .font(.footnote)
                                        .lineLimit(5)
                                        .textSelection(.enabled)
                                    if let report = session.webPlaylistReport {
                                        Text(report).font(.caption).foregroundStyle(.secondary)
                                            .lineLimit(4)
                                            .textSelection(.enabled)
                                    }
                                    HStack {
                                        Link("用浏览器打开影片", destination: session.entry)
                                        Spacer()
                                        if session.recordingDiagnostics || session.handoffMessage != nil || session.webPlaylistReport != nil {
                                            Button("复制诊断") {
                                                UIPasteboard.general.string = [session.site.filmID(for: session.entry),
                                                    session.handoffMessage, session.webPlaylistReport, session.nativeDiagnosticReport]
                                                    .compactMap { $0 }.joined(separator: "\n")
                                            }
                                        }
                                    }.font(.subheadline)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal).padding(.vertical, 8)
                                .background(.regularMaterial)
                            }
                        }
                        .navigationTitle(session.siteRecovery == .webPlayback ? "网页播放" : "站点验证")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { session.cancelSiteHandoff(); presented = false }
                            }
                            ToolbarItemGroup(placement: .confirmationAction) {
                                if session.siteRecovery == .webPlayback {
                                    Button("刷新网页", systemImage: "arrow.clockwise", action: session.refreshSitePlayer)
                                        .labelStyle(.iconOnly)
                                    Button("切回原生", action: session.startSiteHandoff)
                                        .disabled(session.preparingHandoff)
                                } else {
                                    Button("重试原生播放") { presented = false; session.reloadFilm() }
                                }
                            }
                        }
                }
                .task { if await session.presentSitePage() { presented = false } }
                .onDisappear { session.cancelSiteHandoff() }
            }
    }
}

private struct PlayerControls: View {
    @ObservedObject var session: Playback
    @Binding var rate: Double
    @Binding var volume: Double
    let showJump: () -> Void
    @State private var scrub: Double?
    @State private var showVolume = false
    @State private var previousVolume = 1.0

    private var canSeek: Bool { session.mode == .native && session.timeline.canSeek }

    var body: some View {
        let time = session.timeline
        let shown = scrub ?? time.elapsed
        VStack(spacing: 8) {
            HStack {
                Button(action: showJump) {
                    HStack(spacing: 5) {
                        Text(PlayerPreferences.clock(shown))
                        Image(systemName: "clock").font(.caption2)
                    }
                }
                .accessibilityLabel("跳至指定时间，当前 " + PlayerPreferences.clock(shown))
                .disabled(!canSeek)
                Spacer()
                Text("−" + PlayerPreferences.clock(max(0, time.end - shown)))
                    .accessibilityLabel("剩余 " + PlayerPreferences.clock(max(0, time.end - shown)))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.87))
            Slider(value: Binding(get: { min(max(time.start, scrub ?? time.elapsed), max(time.end, time.start + 0.01)) },
                                  set: { scrub = $0 }),
                   in: time.start...max(time.end, time.start + 0.01), onEditingChanged: { editing in
                if !editing, let target = scrub { session.seek(to: target); scrub = nil }
            })
            .tint(.white).disabled(!canSeek).accessibilityLabel("播放进度")
            .accessibilityValue(PlayerPreferences.clock(shown))
            VStack(spacing: 5) {
                jumpRow([30, 10, 5])
                jumpRow([600, 300, 60])
            }.disabled(!canSeek)
            ZStack {
                HStack {
                    Button { showVolume.toggle() } label: {
                        Image(systemName: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: 46, height: 46)
                    }
                    .accessibilityLabel("播放器音量")
                    .popover(isPresented: $showVolume) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("播放器音量").font(.headline)
                            HStack {
                                Button {
                                    if volume > 0 { previousVolume = volume; volume = 0 }
                                    else { volume = max(0.05, previousVolume) }
                                } label: { Image(systemName: volume == 0 ? "speaker.slash" : "speaker.wave.2") }
                                .accessibilityLabel(volume == 0 ? "取消静音" : "静音")
                                Slider(value: $volume, in: 0...1).accessibilityLabel("音量")
                                Text(volume.formatted(.percent.precision(.fractionLength(0))))
                                    .font(.caption.monospacedDigit())
                            }
                        }
                        .padding().frame(width: 260).presentationCompactAdaptation(.popover)
                    }
                    Spacer()
                    Menu {
                        Picker("播放倍速", selection: $rate) {
                            ForEach(PlayerPreferences.rates, id: \.self) { Text(PlayerPreferences.rateLabel($0)).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Text("倍速").foregroundStyle(.secondary)
                            Text(PlayerPreferences.rateLabel(rate)).fontWeight(.semibold)
                        }
                        .font(.caption.monospacedDigit()).padding(.horizontal, 10).frame(minHeight: 38)
                        .background(.white.opacity(0.09), in: .rect(cornerRadius: 8))
                    }
                    .accessibilityLabel("播放倍速，" + PlayerPreferences.rateLabel(rate))
                }
                Button(action: session.togglePlayback) {
                    Image(systemName: session.playing ? "pause.fill" : "play.fill").font(.title2)
                        .frame(width: 54, height: 48)
                }
                .disabled(session.mode != .native)
                .accessibilityLabel(session.playing ? "暂停" : "播放")
            }
        }
        .buttonStyle(.plain)
        .padding(12)
        .background(Color(red: 0.062, green: 0.055, blue: 0.068), in: .rect(cornerRadius: 15))
        .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.055)).allowsHitTesting(false) }
    }

    private func jumpRow(_ offsets: [Int]) -> some View {
        HStack(spacing: 8) {
            jumpButtons(offsets.map { -$0 })
            jumpButtons(Array(offsets.reversed()))
        }
    }

    private func jumpButtons(_ offsets: [Int]) -> some View {
        HStack(spacing: 4) {
            ForEach(offsets, id: \.self) { offset in
                let value = abs(offset)
                let amount = value < 60 ? "\(value)s" : "\(value / 60)m"
                Button { session.skip(offset) } label: {
                    HStack(spacing: 2) {
                        if offset < 0 { Image(systemName: "chevron.left") }
                        Text(amount).monospacedDigit()
                        if offset > 0 { Image(systemName: "chevron.right") }
                    }
                    .font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.68)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(.white.opacity(0.08), in: .rect(cornerRadius: 6))
                }
                .accessibilityLabel((offset < 0 ? "后退" : "前进") + (value < 60 ? "\(value) 秒" : "\(value / 60) 分钟"))
            }
        }
    }
}

private struct JumpToTimeSheet: View {
    let timeline: Playback.Timeline
    let seek: (Double) -> Void
    @State private var selection: Int
    @State private var typing = false
    @State private var input = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(timeline: Playback.Timeline, seek: @escaping (Double) -> Void) {
        self.timeline = timeline
        self.seek = seek
        _selection = State(initialValue: Int(exactly: timeline.elapsed.rounded(.down)) ?? 0)
    }

    private var availableSeconds: ClosedRange<Int>? {
        guard timeline.canSeek, let first = Int(exactly: timeline.start.rounded(.up)),
              let last = Int(exactly: timeline.end.rounded(.down)), first <= last else { return nil }
        return first...last
    }

    private var typedTarget: Double? {
        let parts = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "：", with: ":")
            .split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty, part.count <= 8, part.allSatisfy(\.isNumber),
                  let n = Int(part), index == 0 || n < 60 else { return nil }
            seconds = seconds * 60 + Double(n)
        }
        return timeline.canSeek && seconds >= timeline.start && seconds <= timeline.end ? seconds : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if let bounds = availableSeconds {
                        let position = min(max(selection, bounds.lowerBound), bounds.upperBound)
                        let hour = position / 3600
                        let minute = position / 60 % 60
                        let first = bounds.lowerBound, last = bounds.upperBound
                        let minutes = (hour == first / 3600 ? first / 60 % 60 : 0)...(hour == last / 3600 ? last / 60 % 60 : 59)
                        let seconds = (position / 60 == first / 60 ? first % 60 : 0)...(position / 60 == last / 60 ? last % 60 : 59)
                        HStack(spacing: 4) {
                            wheel("小时", values: (first / 3600)...(last / 3600), selected: hour) {
                                select($0 * 3600 + position % 3600, within: bounds)
                            }
                            wheel("分钟", values: minutes, selected: minute) {
                                select(hour * 3600 + $0 * 60 + position % 60, within: bounds)
                            }
                            wheel("秒", values: seconds, selected: position % 60) {
                                select(position - position % 60 + $0, within: bounds)
                            }
                        }
                        Text(PlayerPreferences.clock(Double(first)) + " – " + PlayerPreferences.clock(Double(last)))
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            .accessibilityLabel("可跳转范围，\(PlayerPreferences.clock(Double(first))) 至 \(PlayerPreferences.clock(Double(last)))")
                        Button("键盘输入", systemImage: "keyboard") {
                            input = ""
                            typing = true
                        }
                        .font(.subheadline)
                    } else {
                        Text("当前没有可跳转的时间").foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
                .frame(maxWidth: 470)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle("跳至时间").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("跳转", systemImage: "checkmark") {
                        guard let bounds = availableSeconds else { return }
                        commit(Double(min(max(selection, bounds.lowerBound), bounds.upperBound)))
                    }
                    .labelStyle(.iconOnly).disabled(availableSeconds == nil)
                }
            }
        }
        .presentationBackground(Color(uiColor: .secondarySystemBackground))
        .presentationDragIndicator(.visible)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(300)])
        .alert("输入时间", isPresented: $typing) {
            TextField("时:分:秒", text: $input).keyboardType(.numbersAndPunctuation)
            Button("取消", role: .cancel) {}
            Button("跳转") { if let typedTarget { commit(typedTarget) } }
                .disabled(typedTarget == nil)
                .keyboardShortcut(.defaultAction)
        } message: {
            Text("输入秒数、分:秒或时:分:秒")
        }
    }

    private func wheel(_ title: LocalizedStringKey, values: ClosedRange<Int>, selected: Int,
                       change: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
            Picker(title, selection: Binding(get: { selected }, set: change)) {
                ForEach(values, id: \.self) { value in
                    Text(verbatim: String(format: "%02d", value)).monospacedDigit().tag(value)
                }
            }
            .pickerStyle(.wheel).labelsHidden()
            .frame(maxWidth: .infinity).frame(height: 132)
            .clipped().contentShape(.rect)
            .accessibilityLabel(title)
        }
        .frame(maxWidth: .infinity)
    }

    private func select(_ seconds: Int, within bounds: ClosedRange<Int>) {
        selection = min(max(seconds, bounds.lowerBound), bounds.upperBound)
    }

    private func commit(_ seconds: Double) { seek(seconds); dismiss() }
}
