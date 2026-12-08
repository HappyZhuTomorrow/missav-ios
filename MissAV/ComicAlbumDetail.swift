import SwiftUI

struct ComicCover: View {
    let book: ComicLink

    var body: some View {
        Color.secondary.opacity(0.15).aspectRatio(3.0 / 4, contentMode: .fit)
            .overlay { PosterImage(urls: book.posterURLs[...]) }
            .clipShape(.rect(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

private struct PosterImage: View {
    let urls: ArraySlice<URL>

    var body: some View {
        if let url = urls.first {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                case .failure: PosterImage(urls: urls.dropFirst())
                default: Color.clear
                }
            }
        } else { Image(systemName: "book.closed").foregroundStyle(.secondary) }
    }
}

struct ComicCard: View {
    let book: ComicLink

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ComicCover(book: book)
            Text(book.name).font(.subheadline).lineLimit(3)
        }
    }
}

struct ComicAlbumDetail: View {
    let book: ComicLink
    @ObservedObject var session: ComicSession
    @EnvironmentObject private var library: FilmLibrary
    @Environment(\.openReader) private var openReader
    @State private var showingComments = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ComicCover(book: book)
                    .frame(maxWidth: 225).padding(.vertical, 12)
                    .frame(maxWidth: .infinity).background(.black)
                VStack(alignment: .leading, spacing: 14) {
                    Text(book.name).font(.title2.bold()).textSelection(.enabled)
                    Text("JM\(book.id)").font(.subheadline.monospaced().bold())
                        .foregroundStyle(rose).textSelection(.enabled)
                    actions
                    Divider()
                    if let details = session.document?.details {
                        metadataRow("作者", names: details.authors)
                        metadataRow("标签", names: details.tags)
                        Divider()
                        Text("简介").font(.headline)
                        Text(details.synopsis.isEmpty ? "暂无简介" : details.synopsis)
                            .font(.body).textSelection(.enabled)
                    }
                    Picker("作品内容", selection: $showingComments) {
                        Text("章节 · \(session.chapters.count)").tag(false)
                        Text("评论").tag(true)
                    }.pickerStyle(.segmented).padding(.top, 4)
                    if showingComments, let details = session.document?.details {
                        comments(details)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(session.chapters) { chapter in
                                Button { openReader(.chapter(book, session.chapters, chapter)) } label: {
                                    HStack {
                                        Text(chapter.name).foregroundStyle(.primary)
                                        Spacer()
                                        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                                    }
                                    .frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Divider()
                            }
                        }
                    }
                }.padding(16)
            }.frame(maxWidth: 800).frame(maxWidth: .infinity)
        }.background(ink)
    }

    private var actions: some View {
        let saved = library.comicResume(book)
        let resume = saved.flatMap { mark in session.chapters.first { $0.id == mark.chapter.id } }
        let favorite = library.comicFavorites.contains { $0.id == book.id }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let chapter = resume ?? session.chapters.first {
                    Button { openReader(.chapter(book, session.chapters, chapter)) } label: {
                        Label(resume == nil ? "开始阅读" : "继续阅读", systemImage: "book.fill")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(.glassProminent)
                }
                Button { library.toggleComic(book) } label: {
                    Label(favorite ? "已收藏" : "收藏", systemImage: favorite ? "heart.fill" : "heart")
                }.buttonStyle(.glass)
            }.controlSize(.large)
            if resume != nil, let saved {
                Text(saved.label).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func metadataRow(_ title: String, names: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary).fixedSize()
            if names.isEmpty { Text("未标注").foregroundStyle(.secondary) }
            else {
                DetailLinkLayout {
                    ForEach(names, id: \.self) { name in
                        let link = CatalogLink(name: name, url: Site.jmcomic.searchURL(for: name))
                        NavigationLink(name, value: LibraryRoute.comicCategory(link))
                            .buttonStyle(.bordered).buttonBorderShape(.capsule)
                            .accessibilityHint("搜索\(title)“\(name)”的漫画")
                    }
                }
            }
        }.font(.subheadline)
    }

    @ViewBuilder private func comments(_ details: ComicDetails) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(details.comments) { comment in
                HStack {
                    Text(comment.author.isEmpty ? "访客" : comment.author).font(.subheadline.bold())
                    Spacer()
                    Text(comment.date).font(.caption).foregroundStyle(.secondary)
                }
                Text(comment.body).textSelection(.enabled)
                Divider()
            }
        }
        switch details.commentState {
        case "idle": ProgressView("正在读取评论").onAppear(perform: session.loadComments)
        case "loading": ProgressView("正在读取评论")
        case "error": Button("评论读取失败，点此重试", action: session.loadComments)
        default:
            if details.comments.isEmpty { Text("暂无评论").foregroundStyle(.secondary) }
            else if details.moreComments { Button("查看更多评论", action: session.loadComments) }
        }
    }
}
