import CoreGraphics
import Foundation

/// Predicts where macOS puts a new virtual display, and whether that moves a user's monitor.
///
/// The virtual display API takes no position. These rules were read from macOS 27.3: a new
/// display starts at main's origin and goes to the cheapest side of main, even when a neighbour
/// is already there. Displays it covers are pushed on by its width or height. A prediction never
/// replaces verification: publication still compares every monitor after the attachment.
struct DisplayPlacement: Sendable {
    private static let step: CGFloat = 16
    private static let smallestWidth: CGFloat = 1_024

    /// The active main monitor, or nil when no user display holds that role.
    let main: CGRect?
    /// Every active user monitor, main included. None of these may move.
    let monitors: [CGRect]
    /// SpaceO displays already attached. These may be pushed.
    let virtual: [CGRect]

    init(main: CGRect?, monitors: [CGRect], virtual: [CGRect] = []) {
        self.main = main
        self.monitors = monitors
        self.virtual = virtual
    }

    /// An inactive mirror follower occupies its master's place, so only active displays count.
    init(configuration: Stage.UserDisplayConfiguration, virtual: [CGRect]) {
        let active = configuration.displays.filter(\.active)
        self.init(main: active.first(where: \.main)?.bounds, monitors: active.map(\.bounds), virtual: virtual)
    }

    func movesNoMonitor(attaching size: CGSize) -> Bool {
        guard let main, main.origin == .zero, size.width > 0, size.height > 0 else { return false }
        let sides: [(origin: CGPoint, push: CGVector)] = [
            (CGPoint(x: 0, y: -size.height), CGVector(dx: 0, dy: -size.height)),
            (CGPoint(x: main.width, y: 0), CGVector(dx: size.width, dy: 0)),
            (CGPoint(x: 0, y: main.height), CGVector(dx: 0, dy: size.height)),
            (CGPoint(x: -size.width, y: 0), CGVector(dx: -size.width, dy: 0)),
        ]
        // The first of equally cheap sides wins: a display as wide as main was measured going right
        // (FINDINGS.md 4.5). If a tie ever goes the other way, the check after attachment catches it.
        let side = sides.dropFirst().reduce(sides[0]) { best, next in
            Self.cost(of: next.origin) < Self.cost(of: best.origin) ? next : best
        }
        return isClear(CGRect(origin: side.origin, size: size), push: side.push)
    }

    /// The first size with `requested`'s shape that moves no monitor: the request itself, then
    /// narrower ones, then the first one wider than main. Width decides the side, because a
    /// display narrower than main goes to its left and any other to its right. Scaled heights
    /// are even, like ordinary display modes: a mode macOS refuses would open the safety circuit.
    func size(near requested: CGSize, admits: (CGSize) -> Bool = { _ in true }) -> CGSize? {
        guard let main, requested.width > 0 else { return nil }
        let narrower = stride(from: requested.width - Self.step, through: Self.smallestWidth, by: -Self.step)
        let wider = ((main.width / Self.step).rounded(.down) + 1) * Self.step
        let scaled = (narrower + [wider]).map { width in
            CGSize(width: width, height: 2 * (requested.height * width / requested.width / 2).rounded(.down))
        }
        return ([requested] + scaled).first { movesNoMonitor(attaching: $0) && admits($0) }
    }

    /// Nil when `size` can attach. Never asks the user to rearrange anything.
    func refusal(attaching size: CGSize) -> String? {
        movesNoMonitor(attaching: size) ? nil : refusal(for: "a \(Int(size.width))x\(Int(size.height)) display")
    }

    var noSizeRefusal: String { refusal(for: "any display size it can use here") }

    private func refusal(for display: String) -> String {
        guard main != nil else { return "SpaceO attached nothing, because macOS reports no active main monitor" }
        return "SpaceO attached nothing, because macOS would move one of your monitors to make room for "
            + display + ". Leave your monitors where they are"
    }

    /// Horizontal distance is cheap, and sharing an edge line with main costs 10% less. Every
    /// side shares one while displays start at main's corner, so the discount never decides.
    private static func cost(of origin: CGPoint) -> CGFloat {
        let distance = pow(origin.x / 4, 2) + pow(origin.y, 2)
        return origin.x == 0 || origin.y == 0 ? distance * 0.9 : distance
    }

    /// Follow the pushes: each covered SpaceO display moves on and may cover another one.
    private func isClear(_ frame: CGRect, push: CGVector) -> Bool {
        var settled = virtual
        var arriving = [frame]
        while let next = arriving.popLast() {
            if monitors.contains(where: { Self.overlap($0, next) }) { return false }
            arriving += settled.filter { Self.overlap($0, next) }.map { $0.offsetBy(dx: push.dx, dy: push.dy) }
            settled.removeAll { Self.overlap($0, next) }
        }
        return true
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        let shared = a.intersection(b)
        return !shared.isNull && shared.width > 0 && shared.height > 0
    }
}
