import SwiftUI

private enum HistoryItem: Identifiable {
    case film(WatchEntry), book(ComicBookmark)

    var id: String {
        switch self { case .film(let entry): entry.id; case .book(let mark): "jmcomic:" + mark.id }
    }
    var site: Site {
        switch self { case .film(let entry): entry.film.site; case .book: .jmcomic }
    }
    var date: Date? {
        switch self { case .film(let entry): entry.date; case .book(let mark): mark.date }
    }
    var title: String {
        switch self { case .film(let entry): entry.film.title; case .book(let mark): mark.book.name }
    }
    var progress: String {
        switch self {
        case .film(let entry): entry.film.code + " · " + PlayerPreferences.clock(entry.seconds)
        case .book(let mark): "JM\(mark.id) · " + mark.label
        }
    }
    var route: LibraryRoute {
        switch self {
        case .film(let entry): .detail(entry.film)
        case .book(let mark): .comic(mark.chapter.readerURL, mark)
        }
    }
}

struct LibraryHistoryView: View {
    @EnvironmentObject private var library: FilmLibrary
    @State private var site: Site?
    @State private var query = ""
    @State private var confirmClear = false

    private var items: [HistoryItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = library.history.map(HistoryItem.film) + library.comicHistory.map(HistoryItem.book)
        return items.filter { item in
            (site == nil || item.site == site) && (term.isEmpty ||
                item.title.localizedCaseInsensitiveContains(term) || item.progress.localizedCaseInsensitiveContains(term))
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    var body: some View {
        VStack(spacing: 0) {
            SiteScopePicker(title: "历史记录范围", selection: $site)
            if items.isEmpty {
                ContentUnavailableView(query.isEmpty ? "暂无历史记录" : "没有匹配的记录", systemImage: "clock")
                    .frame(maxHeight: .infinity)
            } else {
                List(items) { item in
                    NavigationLink(value: item.route) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.title).lineLimit(2)
                            Text(item.site.title + " · " + item.progress).font(.caption).foregroundStyle(.secondary)
                            if let date = item.date {
                                Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }.scrollContentBackground(.hidden)
            }
        }
        .background(ink).navigationTitle("历史记录")
        .searchable(text: $query, prompt: "搜索片名、漫画名或编号")
        .toolbar {
            if !library.history.isEmpty || !library.comicHistory.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) { confirmClear = true }
                }
            }
        }
        .confirmationDialog("清空所有站点的观看与阅读记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空所有记录", role: .destructive) { library.clearHistory() }
            Button("取消", role: .cancel) {}
        }
    }
}

struct SiteScopePicker: View {
    let title: String
    @Binding var selection: Site?

    var body: some View {
        Picker(title, selection: $selection) {
            Text("全部").tag(nil as Site?)
            ForEach(Site.allCases, id: \.self) { site in Text(site.title).tag(Optional(site)) }
        }.pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
    }
}
