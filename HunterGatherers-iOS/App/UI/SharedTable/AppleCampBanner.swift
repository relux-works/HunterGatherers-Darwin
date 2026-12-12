import ImageIO
import SwiftUI

struct AppleCampBanner: View {
    private static let valley: CGImage? = {
        guard let url = Bundle.main.url(forResource: "valley", withExtension: "webp"),
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }()

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let valley = Self.valley {
                GeometryReader { proxy in
                    Image(decorative: valley, scale: 1).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                }
            } else {
                Color.teal
            }
            LinearGradient(colors: [.clear, .black.opacity(0.70)], startPoint: .top, endPoint: .bottom)
            Text("Tundra Clans").font(.system(.largeTitle, design: .serif, weight: .bold))
                .foregroundStyle(.white).padding()
        }.frame(height: 155).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityAddTraits(.isHeader)
    }
}
