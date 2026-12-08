import SwiftUI

struct SiteEntrance: View {
    let enter: (Site) -> Void
    @ScaledMetric private var cardHeight: CGFloat = 108

    init(enter: @escaping (Site) -> Void) { self.enter = enter }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("选择站点").font(.largeTitle.bold()).padding(.bottom, 12)
                ForEach(Site.allCases, id: \.self) { site in
                    Button { enter(site) } label: {
                        HStack(spacing: 16) {
                            Image(systemName: symbol(site)).font(.system(size: 34, weight: .medium))
                                .frame(width: 52).accessibilityHidden(true)
                            Text(site.title).font(.title2.bold())
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.headline).accessibilityHidden(true)
                        }
                        .padding(.horizontal, 22).frame(minHeight: cardHeight)
                        .background {
                            LinearGradient(colors: [color(site), color(site).opacity(0.34)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        }
                        .clipShape(.rect(cornerRadius: 20))
                    }.buttonStyle(.plain)
                }
            }
            .padding(24).frame(maxWidth: 560)
            .frame(maxWidth: .infinity).containerRelativeFrame(.vertical) { height, _ in
                max(height, cardHeight * 3 + 180)
            }
        }
        .scrollBounceBehavior(.basedOnSize).background(ink.ignoresSafeArea())
        .foregroundStyle(.white)
    }

    private func symbol(_ site: Site) -> String {
        switch site {
        case .missav: "film.stack"
        case .hanime1: "play.rectangle.on.rectangle.fill"
        case .jmcomic: "books.vertical.fill"
        }
    }

    private func color(_ site: Site) -> Color {
        switch site {
        case .missav: Color(red: 0.52, green: 0.17, blue: 0.32)
        case .hanime1: Color(red: 0.30, green: 0.24, blue: 0.54)
        case .jmcomic: Color(red: 0.52, green: 0.31, blue: 0.14)
        }
    }
}
