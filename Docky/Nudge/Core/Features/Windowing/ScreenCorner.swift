import Foundation
enum ScreenCorner: String, CaseIterable, Codable, Hashable, Sendable {
    case topLeading = "Top Left"
    case topTrailing = "Top Right"
    case bottomLeading = "Bottom Left"
    case bottomTrailing = "Bottom Right"
}
