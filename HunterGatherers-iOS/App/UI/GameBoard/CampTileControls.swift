import SwiftUI

/// Compact native controls used on both the local and shared tables. Each action owns a 44-point target.
struct CampTileRotationControls: View {
    let left: () -> Void
    let right: () -> Void
    let idPrefix: String
    var axis: Axis = .horizontal
    @Environment(\.locale) private var locale

    var body: some View {
        let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            CampTileTool(
                icon: "arrow.counterclockwise", label: CampStyle.text(locale, "Rotate 90° left", "Повернуть влево на 90°"),
                id: idPrefix + ".left", iconSize: 20, action: left)
            CampTileTool(
                icon: "arrow.clockwise", label: CampStyle.text(locale, "Rotate 90° right", "Повернуть вправо на 90°"),
                id: idPrefix + ".right", iconSize: 20, action: right)
        }
        .background(CampStyle.raised, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(CampStyle.line).allowsHitTesting(false))
    }
}

struct CampPlacementTools: View {
    static let size = CGSize(width: 176, height: 44)
    let canConfirm: Bool
    let rotateLeft: () -> Void
    let rotateRight: () -> Void
    let confirm: () -> Void
    let cancel: () -> Void
    let idPrefix: String
    var confirmID: String? = nil
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 0) {
            CampTileTool(
                icon: "arrow.counterclockwise", label: CampStyle.text(locale, "Rotate 90° left", "Повернуть влево на 90°"),
                id: idPrefix + ".left", iconSize: 20, action: rotateLeft)
            CampTileTool(
                icon: "checkmark", label: CampStyle.text(locale, "Place tile", "Положить тайл"),
                id: confirmID ?? idPrefix + ".confirm", primary: true, action: confirm
            ).disabled(!canConfirm)
            CampTileTool(
                icon: "arrow.clockwise", label: CampStyle.text(locale, "Rotate 90° right", "Повернуть вправо на 90°"),
                id: idPrefix + ".right", iconSize: 20, action: rotateRight)
            CampTileTool(
                icon: "xmark", label: CampStyle.text(locale, "Return tile to hand", "Вернуть тайл в руку"),
                id: idPrefix + ".cancel", action: cancel)
        }
        .background(CampStyle.night, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(CampStyle.line).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
    }
}

struct CampTileTool: View {
    let icon: String
    let label: String
    let id: String
    var primary = false
    var iconSize: CGFloat = 16
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(
                    primary && enabled ? CampStyle.night : (enabled ? CampStyle.paper : CampStyle.muted.opacity(0.55))
                )
                .frame(width: 34, height: 34)
                .background(primary && enabled ? CampStyle.gold : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(CampTilePressStyle()).help(label).accessibilityLabel(label).accessibilityIdentifier(id)
    }
}

/// The same four line drawings mark a role choice and its settled piece at any zoom.
struct CampRoleGlyph: View {
    let role: String
    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let rect = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            context.stroke(
                Self.path(role: role, in: rect), with: .foreground,
                style: StrokeStyle(lineWidth: side * 0.075, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true)
    }

    static func path(role: String, in rect: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var p = Path()
        func line(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            p.move(to: pt(x, y))
            p.addLine(to: pt(x2, y2))
        }
        switch role {
        case "fisher":
            // Flexible rod, suspended line and its curved hook.
            p.move(to: pt(0.13, 0.87))
            p.addQuadCurve(to: pt(0.77, 0.15), control: pt(0.44, 0.15))
            p.addLine(to: pt(0.81, 0.66))
            p.addQuadCurve(to: pt(0.60, 0.70), control: pt(0.78, 0.90))
            line(0.21, 0.78, 0.29, 0.83)
        case "gatherer":
            p.move(to: pt(0.10, 0.45))
            p.addLine(to: pt(0.90, 0.45))
            p.addLine(to: pt(0.76, 0.83))
            p.addLine(to: pt(0.25, 0.83))
            p.closeSubpath()
            p.move(to: pt(0.32, 0.43))
            p.addQuadCurve(to: pt(0.68, 0.43), control: pt(0.50, -0.05))
            line(0.20, 0.62, 0.81, 0.62)
            line(0.38, 0.48, 0.42, 0.78)
            line(0.64, 0.48, 0.59, 0.78)
        case "hunter":
            // Two pairs of cloven tracks on a diagonal trail.
            let steps: [(CGFloat, CGFloat)] = [(0.24, 0.60), (0.54, 0.18)]
            for (x, y) in steps {
                p.move(to: pt(x, y))
                p.addQuadCurve(to: pt(x + 0.04, y + 0.26), control: pt(x - 0.09, y + 0.18))
                p.addQuadCurve(to: pt(x, y), control: pt(x + 0.10, y + 0.15))
                p.move(to: pt(x + 0.17, y - 0.04))
                p.addQuadCurve(to: pt(x + 0.15, y + 0.21), control: pt(x + 0.25, y + 0.12))
                p.addQuadCurve(to: pt(x + 0.17, y - 0.04), control: pt(x + 0.08, y + 0.12))
            }
        default:
            p.move(to: pt(0.09, 0.83))
            p.addLine(to: pt(0.50, 0.18))
            p.addLine(to: pt(0.92, 0.83))
            p.closeSubpath()
            p.move(to: pt(0.35, 0.80))
            p.addLine(to: pt(0.50, 0.51))
            p.addLine(to: pt(0.65, 0.8))
            line(0.42, 0.08, 0.55, 0.27)
            line(0.58, 0.08, 0.47, 0.24)
        }
        return p
    }
}

/// A site has one circular hit area. Its distinct choices share the artwork inside that circle.
struct CampRoleBadgeGlyphs<Glyph: View>: View {
    let roles: [String]
    let diameter: CGFloat
    let singleSide: CGFloat
    @ViewBuilder let glyph: (String) -> Glyph

    var body: some View {
        let distinct = roles.reduce(into: [String]()) { result, role in
            if !result.contains(role) { result.append(role) }
        }
        Group {
            if distinct.count == 1, let role = distinct.first {
                glyph(role).frame(width: singleSide, height: singleSide)
            } else {
                HStack(spacing: 0) {
                    ForEach(distinct, id: \.self) { role in glyph(role).padding(1) }
                }.padding(4)
            }
        }.frame(width: diameter, height: diameter)
    }
}

struct CampTilePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

/// Naming every available role makes the round map symbols understandable before the first touch.
/// Selecting a name highlights its actual terrain. Committing still requires a separate site choice.
struct CampRoleLegend: View {
    let roles: [String]
    let selected: String?
    let pick: (String) -> Void
    @Environment(\.locale) private var locale

    @ScaledMetric(relativeTo: .body) private var symbolSize: CGFloat = 24

    var body: some View {
        let known = ["gatherer", "fisher", "hunter", "hut"].filter(roles.contains)
        // SwiftUI measures complete translated labels at the player's preferred type size.
        // Wrap whole buttons into rows, keeping each word alongside its illustration.
        ViewThatFits(in: .horizontal) {
            row(known)
            if known.count > 2 {
                VStack(alignment: .leading, spacing: 4) {
                    row(Array(known.prefix(2)))
                    row(Array(known.dropFirst(2)))
                }.fixedSize(horizontal: true, vertical: false)
            }
            column(known)
            ScrollView(.horizontal) { column(known) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ roles: [String]) -> some View {
        HStack(spacing: 7) { ForEach(roles, id: \.self) { roleButton($0) } }
            .fixedSize(horizontal: true, vertical: false)
    }

    private func column(_ roles: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) { ForEach(roles, id: \.self) { roleButton($0) } }
            .fixedSize(horizontal: true, vertical: false)
    }

    private func roleButton(_ role: String) -> some View {
        let title = name(role)
        return Button { pick(role) } label: {
            HStack(spacing: 6) {
                CampRoleGlyph(role: role).foregroundStyle(CampStyle.gold)
                    .frame(width: min(symbolSize, 34), height: min(symbolSize, 34))
                Text(verbatim: title).font(.callout.weight(.medium)).foregroundStyle(CampStyle.paper)
                    .fixedSize(horizontal: true, vertical: false)
            }.padding(.horizontal, 5).frame(minHeight: 44)
            .background(selected == role ? CampStyle.raised : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }.buttonStyle(CampTilePressStyle()).accessibilityLabel(title)
        .accessibilityAddTraits(selected == role ? .isSelected : [])
        .accessibilityHint(CampStyle.text(locale, "Highlight available sites on the tile", "Подсветить доступные участки тайла"))
        .accessibilityIdentifier("role.legend." + role)
    }

    private func name(_ role: String) -> String {
        switch role {
        case "gatherer": return CampStyle.text(locale, "Gatherer", "Собиратель")
        case "hunter": return CampStyle.text(locale, "Hunter", "Охотник")
        case "hut": return CampStyle.text(locale, "Hut", "Хижина")
        default: return CampStyle.text(locale, "Fisher", "Рыбак")
        }
    }
}
