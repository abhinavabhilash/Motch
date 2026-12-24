import SwiftUI

/// Continuous silhouette for the Motch island.
/// - On notched displays: concave top "ears" flare smoothly into the top bezel,
///   with rounded bottom corners matching the hardware cutout.
/// - On non-notched displays: renders as a smooth floating capsule/pill.
struct IslandShape: Shape {
    var topEarRadius: CGFloat
    var bottomCornerRadius: CGFloat
    var isAttachedToTopEdge: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topEarRadius, bottomCornerRadius) }
        set {
            topEarRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        if !isAttachedToTopEdge {
            let maxR = min(rect.width, rect.height) / 2
            let clamped = min(bottomCornerRadius, maxR)
            return RoundedRectangle(cornerRadius: clamped, style: .continuous).path(in: rect)
        }

        let ear = max(0, min(topEarRadius, rect.width / 4, rect.height / 2))
        let maxBottomR = min((rect.width - ear * 2) / 2, rect.height - ear)
        let bottomR = max(0, min(bottomCornerRadius, maxBottomR))

        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY

        var path = Path()
        // Top-left outer flare point hugging the bezel.
        path.move(to: CGPoint(x: minX, y: minY))

        // Concave left ear curving down into the left vertical wall.
        path.addQuadCurve(
            to: CGPoint(x: minX + ear, y: minY + ear),
            control: CGPoint(x: minX + ear, y: minY)
        )

        // Left vertical edge down to bottom-left corner.
        path.addLine(to: CGPoint(x: minX + ear, y: maxY - bottomR))

        // Rounded bottom-left corner.
        path.addQuadCurve(
            to: CGPoint(x: minX + ear + bottomR, y: maxY),
            control: CGPoint(x: minX + ear, y: maxY)
        )

        // Bottom edge across to bottom-right corner.
        path.addLine(to: CGPoint(x: maxX - ear - bottomR, y: maxY))

        // Rounded bottom-right corner.
        path.addQuadCurve(
            to: CGPoint(x: maxX - ear, y: maxY - bottomR),
            control: CGPoint(x: maxX - ear, y: maxY)
        )

        // Right vertical edge up to concave right ear.
        path.addLine(to: CGPoint(x: maxX - ear, y: minY + ear))

        // Concave right ear flaring outward into the bezel.
        path.addQuadCurve(
            to: CGPoint(x: maxX, y: minY),
            control: CGPoint(x: maxX - ear, y: minY)
        )

        path.closeSubpath()
        return path
    }
}
