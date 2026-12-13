import HunterGatherersCore
import SwiftUI

struct CampBoardSurface: View {
    let offset: CGSize
    let side: CGFloat
    let cells: [CampTablePresentation.Cell]
    let selected: Coordinate?

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let center = GameBoardLogic.boardOrigin(size: size, offset: offset)
            context.fill(
                Path(rect),
                with: .radialGradient(
                    Gradient(colors: [Color(red: 0.19, green: 0.32, blue: 0.29), CampStyle.night]),
                    center: CGPoint(x: size.width * 0.45, y: size.height * 0.42), startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.79))
            guard side > 1 else { return }
            var grid = Path()
            let firstX = (center.x - side / 2).truncatingRemainder(dividingBy: side) - side
            let firstY = (center.y - side / 2).truncatingRemainder(dividingBy: side) - side
            for x in stride(from: firstX, through: size.width, by: side) {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: firstY, through: size.height, by: side) {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(CampStyle.paper.opacity(0.09)), lineWidth: 0.7)
            for cell in cells {
                let point = GameBoardLogic.point(for: cell.coordinate, origin: center, tileSize: side, zoom: 1)
                let bounds = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side).insetBy(
                    dx: 2, dy: 2)
                guard bounds.intersects(rect) else { continue }
                let outline = Path(roundedRect: bounds, cornerRadius: min(5, side / 12))
                let isSelected = selected == cell.coordinate
                let tint = isSelected ? CampStyle.gold : Color(red: 0.72, green: 0.84, blue: 0.68)
                context.fill(outline, with: .color(tint.opacity(isSelected ? 0.20 : 0.12)))
                context.stroke(
                    outline, with: .color(tint.opacity(isSelected ? 1 : 0.64)),
                    style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: isSelected ? [] : [5, 4]))
                let r = min(9, side * 0.10)
                var plus = Path()
                plus.move(to: CGPoint(x: point.x - r, y: point.y))
                plus.addLine(to: CGPoint(x: point.x + r, y: point.y))
                plus.move(to: CGPoint(x: point.x, y: point.y - r))
                plus.addLine(to: CGPoint(x: point.x, y: point.y + r))
                context.stroke(plus, with: .color(tint), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}
