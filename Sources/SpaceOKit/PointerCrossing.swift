import Foundation

/// A shared edge in logical display points. Offsets are relative to the user's
/// top-left corner, including for screens to the left of or above the main one.
public struct PointerCrossing: Encodable, Sendable, Equatable {
    public enum Edge: String, Encodable, Sendable { case left, right, top, bottom }
    public let userDisplayID: UInt32
    public let spaceODisplayID: UInt32
    public let edge: Edge
    public let start: CGFloat
    public let end: CGFloat

    var summary: String {
        let origin = edge == .left || edge == .right ? "top" : "left"
        return "display \(userDisplayID) \(edge.rawValue) edge, "
            + String(format: "%.0f–%.0f pt from %@", start, end, origin)
            + " → SpaceO \(spaceODisplayID)"
    }

    /// Missing or overlapping geometry is unknown, never evidence of isolation.
    static func measure(users: [(UInt32, CGRect)], virtual: [(UInt32, CGRect)]) -> [Self]? {
        guard !virtual.isEmpty else { return [] }
        guard !users.isEmpty, (users + virtual).allSatisfy({ _, rect in
            !rect.isNull && !rect.isInfinite && rect.width > 0 && rect.height > 0
                && rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite
        }) else { return nil }

        var crossings: [Self] = []
        for (userID, user) in users {
            for (virtualID, screen) in virtual {
                // Shared edges have zero area, even if the intersection is non-null.
                let overlap = user.intersection(screen)
                if !overlap.isNull && overlap.width > 0 && overlap.height > 0 { return nil }
                let edge: Edge
                if user.maxX == screen.minX { edge = .right }
                else if user.minX == screen.maxX { edge = .left }
                else if user.maxY == screen.minY { edge = .bottom }
                else if user.minY == screen.maxY { edge = .top }
                else { continue }

                let vertical = edge == .left || edge == .right
                let origin = vertical ? user.minY : user.minX
                let start = max(origin, vertical ? screen.minY : screen.minX)
                let end = vertical ? min(user.maxY, screen.maxY) : min(user.maxX, screen.maxX)
                guard start < end else { continue }
                crossings.append(Self(userDisplayID: userID, spaceODisplayID: virtualID,
                                      edge: edge, start: start - origin, end: end - origin))
            }
        }
        return crossings
    }
}
