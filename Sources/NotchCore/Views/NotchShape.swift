import SwiftUI

public struct NotchShape: Shape {
    public var topEarRadius: CGFloat
    public var bottomCornerRadius: CGFloat
    public var isFloatingPill: Bool

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topEarRadius, bottomCornerRadius) }
        set {
            topEarRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    public init(
        topEarRadius: CGFloat = 8,
        bottomCornerRadius: CGFloat = 12,
        isFloatingPill: Bool = false
    ) {
        self.topEarRadius = topEarRadius
        self.bottomCornerRadius = bottomCornerRadius
        self.isFloatingPill = isFloatingPill
    }

    public func path(in rect: CGRect) -> Path {
        if isFloatingPill || topEarRadius <= 0.5 {
            let radius = min(bottomCornerRadius, min(rect.width, rect.height) / 2)
            return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
        }

        let ear = min(topEarRadius, min(rect.width / 4, rect.height / 2))
        let bodyWidth = max(rect.width - ear * 2, 2)
        let bottom = min(bottomCornerRadius, min(bodyWidth / 2, max(rect.height - ear, 1)))

        let leftBodyX = rect.minX + ear
        let rightBodyX = rect.maxX - ear

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // Top-left concave ear flaring outward into the top bezel
        path.addQuadCurve(
            to: CGPoint(x: leftBodyX, y: rect.minY + ear),
            control: CGPoint(x: leftBodyX, y: rect.minY)
        )

        // Left vertical edge down to bottom-left corner
        path.addLine(to: CGPoint(x: leftBodyX, y: rect.maxY - bottom))

        // Bottom-left rounded corner
        path.addQuadCurve(
            to: CGPoint(x: leftBodyX + bottom, y: rect.maxY),
            control: CGPoint(x: leftBodyX, y: rect.maxY)
        )

        // Bottom edge
        path.addLine(to: CGPoint(x: rightBodyX - bottom, y: rect.maxY))

        // Bottom-right rounded corner
        path.addQuadCurve(
            to: CGPoint(x: rightBodyX, y: rect.maxY - bottom),
            control: CGPoint(x: rightBodyX, y: rect.maxY)
        )

        // Right vertical edge up to top-right ear
        path.addLine(to: CGPoint(x: rightBodyX, y: rect.minY + ear))

        // Top-right concave ear
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rightBodyX, y: rect.minY)
        )

        path.closeSubpath()
        return path
    }
}
