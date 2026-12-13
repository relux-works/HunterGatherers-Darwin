import Foundation
import ImageIO
import SwiftUI

enum CampStyle {
    static let night = Color(red: 0.027, green: 0.118, blue: 0.133)
    static let surface = Color(red: 0.065, green: 0.165, blue: 0.175)
    static let raised = Color(red: 0.098, green: 0.212, blue: 0.227)
    static let paper = Color(red: 0.961, green: 0.922, blue: 0.867)
    static let muted = Color(red: 0.678, green: 0.773, blue: 0.741)
    static let gold = Color(red: 0.945, green: 0.741, blue: 0.459)
    static let line = Color(red: 0.258, green: 0.353, blue: 0.344)
    static let controlEdge = Color(red: 0.48, green: 0.60, blue: 0.56)

    static func heading(_ size: CGFloat) -> Font {
        .system(size: size, weight: .medium, design: .serif)
    }

    static func text(_ locale: Locale, _ en: String, _ ru: String) -> String {
        CampLanguage.text(locale, en, ru)
    }
}

/// Render the single bundled landscape at its intrinsic proportions. Align the
/// right-hand mammoth in narrow layouts instead of stretching the panorama.
struct CampPanorama: View {
    private static let image: CGImage? = {
        guard let url = Bundle.main.url(forResource: "valley", withExtension: "webp"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                CampStyle.surface
                if let image = Self.image {
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
                        .clipped()
                }
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct CampMark: View {
    var body: some View {
        Canvas { context, size in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * size.width, y: y * size.height)
            }
            var path = Path()
            path.move(to: point(0.06, 0.89))
            path.addLine(to: point(0.50, 0.09))
            path.addLine(to: point(0.94, 0.89))
            path.closeSubpath()
            path.move(to: point(0.27, 0.89))
            path.addLine(to: point(0.50, 0.47))
            path.addLine(to: point(0.73, 0.89))
            path.move(to: point(0.39, 0.3))
            path.addLine(to: point(0.62, 0.71))
            context.stroke(path, with: .color(CampStyle.gold), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct CampButtonStyle: ButtonStyle {
    var primary = false
    var fill = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(fill ? .subheadline.weight(.semibold) : .headline)
            .padding(.horizontal, fill ? 8 : 18)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: 44)
            .foregroundStyle(primary ? CampStyle.night : CampStyle.paper)
            .background(primary ? CampStyle.gold : CampStyle.raised, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(primary ? .clear : (contrast == .increased ? CampStyle.paper : CampStyle.controlEdge),
                                  lineWidth: contrast == .increased ? 2 : 1)
            }
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.48)
            .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct CampUtilityLabel: View {
    let title: String
    let icon: String
    var compact = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    var body: some View {
        Group {
            if #available(macOS 26, iOS 26, *), !reduceTransparency, contrast == .standard {
                content.glassEffect(.regular, in: .capsule)
            } else {
                content.background(CampStyle.raised, in: Capsule())
                    .overlay { Capsule().strokeBorder(contrast == .increased ? CampStyle.paper : CampStyle.controlEdge) }
            }
        }
        .onHover { hovered = $0 }
        .accessibilityLabel(Text(verbatim: title))
        .help(title)
    }

    private var content: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
            if !compact { Text(verbatim: title).font(.subheadline.weight(.semibold)) }
        }
        .foregroundStyle(hovered ? CampStyle.gold : CampStyle.paper)
        .padding(.horizontal, compact ? 12 : 14)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Capsule())
    }
}

struct CampSectionTitle: View {
    let title: String
    let icon: String
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon).foregroundStyle(CampStyle.gold).accessibilityHidden(true)
            Text(verbatim: title).font(.system(.title2, design: .serif, weight: .medium))
                .foregroundStyle(CampStyle.paper).accessibilityAddTraits(.isHeader)
            Rectangle().fill(CampStyle.line).frame(height: 1).accessibilityHidden(true)
        }
    }
}
