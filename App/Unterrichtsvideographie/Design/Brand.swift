import SwiftUI

/// The logo: a V marking one moment between an in point and an out point.
/// Drawn on a 58 by 46 grid; `docs/brand/mark.svg` holds the same outline.
struct BrandMark: Shape {
    static let aspectRatio: CGFloat = 58.0 / 46.0

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 58, rect.height / 46)
        let origin = CGPoint(x: rect.midX - 29 * scale, y: rect.midY - 23 * scale)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }
        let inPoint = [(0, 29), (7.5, 29), (7.5, 38.5), (20.58, 38.5), (24, 46), (0, 46)] as [(CGFloat, CGFloat)]
        var path = Path()
        path.addLines([(8, 0), (20.5, 0), (29, 18.62), (37.5, 0), (50, 0), (29, 46)].map { point($0.0, $0.1) })
        path.closeSubpath()
        path.addLines(inPoint.map { point($0.0, $0.1) })
        path.closeSubpath()
        path.addLines(inPoint.map { point(58 - $0.0, $0.1) })
        path.closeSubpath()
        return path
    }
}

/// Mark and wordmark. The wordmark is outlined artwork, so it needs no bundled font.
struct BrandLockup: View {
    @ScaledMetric(relativeTo: .headline) private var height: CGFloat = 17

    var body: some View {
        HStack(alignment: .top, spacing: height * 0.3) {
            BrandMark()
                .fill(Ink.human)
                .frame(width: height * BrandMark.aspectRatio, height: height)
            Image("BrandWordmark")
                .resizable()
                .renderingMode(.template)
                .aspectRatio(contentMode: .fit)
                // The artwork spans ascender to descender; its cap height is 70 % of that.
                .frame(height: height / 0.7)
                .foregroundStyle(Ink.primary)
                .padding(.top, -height * 0.1)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Videographr")
        .accessibilityAddTraits(.isHeader)
    }
}

/// The V alone: one note at one moment of the recording. The tip marks the time.
struct MomentMarker: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines([(0, 0), (12.5, 0), (21, 18.62), (29.5, 0), (42, 0), (21, 46)].map { x, y in
            CGPoint(x: rect.minX + x / 42 * rect.width, y: rect.minY + y / 46 * rect.height)
        })
        path.closeSubpath()
        return path
    }
}

/// A stretch of time: a rail with an upright in point and out point.
struct RangeRail: Shape {
    var thickness: CGFloat = 4
    var edge: CGFloat = 3

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(CGRect(x: rect.minX, y: rect.maxY - thickness, width: rect.width, height: thickness))
        path.addRect(CGRect(x: rect.minX, y: rect.minY, width: edge, height: rect.height))
        path.addRect(CGRect(x: max(rect.minX, rect.maxX - edge), y: rect.minY, width: edge, height: rect.height))
        return path
    }
}
