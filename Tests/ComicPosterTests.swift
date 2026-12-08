import Foundation

@main
enum ComicPosterTests {
    static func main() throws {
        let album = URL(string: "https://18comic.vip/album/302779")!
        let target = URL(string: "https://cdn-msp3.18comic.vip/media/albums/302779_3x4.jpg")!
        let page = URL(string: "https://images.example/media/photos/302779/00001.webp")!
        let neighbor = URL(string: "https://images.example/media/albums/302778_3x4.jpg")!
        let observed = URL(string: "https://images.example/media/albums/302779_3x4.jpg?v=7")!
        let listed = URL(string: "https://images.example/posters/river.jpg")!

        // This is the payload saved by earlier builds for a random album.
        let oldJSON = #"{"name":"River","url":"https://18comic.vip/album/302779","cover":"https://images.example/media/photos/302779/00001.webp"}"#
        let saved = try JSONDecoder().decode(ComicLink.self, from: Data(oldJSON.utf8))
        precondition(saved.posterURLs == [target])
        for unsuitable in [nil, page, neighbor, URL(string: "https://images.example/shuffle.gif")] {
            precondition(ComicLink(url: album, name: "River", cover: unsuitable).posterURLs == [target])
        }
        precondition(ComicLink(url: album, name: "River", cover: observed).posterURLs == [observed, target])
        precondition(ComicLink(url: album, name: "River", cover: target).posterURLs == [target])
        precondition(ComicLink(url: album, name: "River", cover: listed, listedCover: true).posterURLs == [listed, target])
        precondition(ComicLink(url: album, name: "River", cover: page, listedCover: true).posterURLs == [target])
        precondition(ComicLink(url: album, name: "River", cover: neighbor, listedCover: true).posterURLs == [target])
        print("Comic poster selection and legacy decoding passed")
    }
}
