import CoreTransferable
import Foundation
import TundraRoomKit
import UniformTypeIdentifiers

/// A drag carries the current view's nonce and confirmed board revision inside this process only.
struct SharedHandDrag: Codable, Transferable {
    let source: UUID
    let context: TableMoveContext
    let rotation: Int

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "org.tundraclans.board-tile", conformingTo: .data))
            .visibility(.ownProcess)
    }
}

struct SharedMapExtent {
    let x, y, width, height: Int

    init(points: [TablePoint]) {
        x = min(-1, points.map(\.x).min() ?? 0)
        y = min(-1, points.map(\.y).min() ?? 0)
        width = max(1, points.map(\.x).max() ?? 0) - x + 1
        height = max(1, points.map(\.y).max() ?? 0) - y + 1
    }
}
