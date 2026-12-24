import SwiftUI

/// Continuous silhouette for the Motch island.
/// - On notched displays: straight vertical sides meeting the top bezel squarely,
///   with smooth rounded bottom corners.
/// - On non-notched displays: renders as a smooth floating capsule/pill.
struct IslandShape: Shape {
    var bottomCornerRadius: CGFloat
    var isAttachedToTopEdge: Bool

    var animatableData: CGFloat {
        get { bottomCornerRadius }
        set { bottomCornerRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        if !isAttachedToTopEdge {
            let maxR = min(rect.width, rect.height) / 2
            let clamped = min(bottomCornerRadius, maxR)
            return RoundedRectangle(cornerRadius: clamped, style: .continuous).path(in: rect)
        }

        let maxBottomR = min(rect.width / 2, rect.height)
        let bottomR = max(0, min(bottomCornerRadius, maxBottomR))

        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY

        var path = Path()
        // Extend slightly straight up past the top edge when attached to the bezel
        // so subpixel scaling never leaves a hairline gap at the screen border.
        let topY = minY - 2
        path.move(to: CGPoint(x: minX, y: topY))

        // Straight left vertical edge down to bottom-left corner.
        path.addLine(to: CGPoint(x: minX, y: maxY - bottomR))

        // Smooth rounded bottom-left corner.
        path.addQuadCurve(
            to: CGPoint(x: minX + bottomR, y: maxY),
            control: CGPoint(x: minX, y: maxY)
        )

        // Bottom edge across to bottom-right corner.
        path.addLine(to: CGPoint(x: maxX - bottomR, y: maxY))

        // Smooth rounded bottom-right corner.
        path.addQuadCurve(
            to: CGPoint(x: maxX, y: maxY - bottomR),
            control: CGPoint(x: maxX, y: maxY)
        )

        // Straight right vertical edge all the way up past the bezel.
        path.addLine(to: CGPoint(x: maxX, y: topY))

        path.closeSubpath()
        return path
    }
}

/// Open perimeter path tracing only the visible outer edges of the island
/// (omitting the top edge hidden behind the physical bezel on notched displays).
/// Used with `.trim(from: 0, to: progress)` for the illuminated charge / timer rim.
struct IslandEdgePath: Shape {
    var bottomCornerRadius: CGFloat
    var isAttachedToTopEdge: Bool

    var animatableData: CGFloat {
        get { bottomCornerRadius }
        set { bottomCornerRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        if !isAttachedToTopEdge {
            let maxR = min(rect.width, rect.height) / 2
            let clamped = min(bottomCornerRadius, maxR)
            return RoundedRectangle(cornerRadius: clamped, style: .continuous).path(in: rect)
        }

        let maxBottomR = min(rect.width / 2, rect.height)
        let bottomR = max(0, min(bottomCornerRadius, maxBottomR))

        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY

        var path = Path()
        // Open path: starts at top-left bezel edge, runs down the left wall,
        // around the bottom corners and edge, and back up the right wall.
        path.move(to: CGPoint(x: minX, y: minY))
        path.addLine(to: CGPoint(x: minX, y: maxY - bottomR))
        path.addQuadCurve(
            to: CGPoint(x: minX + bottomR, y: maxY),
            control: CGPoint(x: minX, y: maxY)
        )
        path.addLine(to: CGPoint(x: maxX - bottomR, y: maxY))
        path.addQuadCurve(
            to: CGPoint(x: maxX, y: maxY - bottomR),
            control: CGPoint(x: maxX, y: maxY)
        )
        path.addLine(to: CGPoint(x: maxX, y: minY))
        return path
    }
}
