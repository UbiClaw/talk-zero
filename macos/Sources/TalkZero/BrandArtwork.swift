import CoreGraphics
import Foundation

/// Shared vector geometry for the app, Dock icon, and exported website SVG.
enum BrandArtwork {
    enum Segment {
        case move(CGFloat, CGFloat), line(CGFloat, CGFloat)
        case curve(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)
        case close
    }
    static let background = CGColor(srgbRed: 245 / 255, green: 204 / 255, blue: 64 / 255, alpha: 1)
    static let ink = CGColor(srgbRed: 48 / 255, green: 39 / 255, blue: 16 / 255, alpha: 1)
    static let backgroundRect = CGRect(x: 64, y: 64, width: 896, height: 896)
    static let cornerRadius: CGFloat = 236
    static let lineWidth: CGFloat = 36
    static let bubble: [Segment] = [
        .move(599, 345), .line(347, 345), .curve(297, 345, 257, 385, 257, 435),
        .line(257, 565), .curve(257, 615, 297, 655, 347, 655), .line(355, 655),
        .line(355, 741), .line(463, 655), .line(631, 655),
        .curve(681, 655, 721, 615, 721, 565), .line(721, 462),
    ]
    // The left and bottom tips align with the bubble's y=345 and x=721 axes.
    static let sparkle: [Segment] = [
        .move(721, 266.25), .curve(728.5, 318.75, 746, 337.5, 798.5, 345),
        .curve(746, 352.5, 728.5, 371.25, 721, 423.75),
        .curve(713.5, 371.25, 696, 352.5, 643.5, 345),
        .curve(696, 337.5, 713.5, 318.75, 721, 266.25), .close,
    ]
    static func path(_ segments: [Segment]) -> CGPath {
        let result = CGMutablePath()
        for segment in segments {
            switch segment {
            case let .move(x, y): result.move(to: CGPoint(x: x, y: y))
            case let .line(x, y): result.addLine(to: CGPoint(x: x, y: y))
            case let .curve(x1, y1, x2, y2, x, y):
                result.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
            case .close: result.closeSubpath()
            }
        }
        return result
    }
    static let backgroundPath = CGPath(roundedRect: backgroundRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    static let bubblePath = path(bubble)
    static let sparklePath = path(sparkle)

    /// Draw into an SVG-style coordinate space with its origin at the top left.
    static func draw(in context: CGContext) {
        context.setFillColor(background)
        context.addPath(backgroundPath); context.fillPath()
        context.setStrokeColor(ink); context.setLineWidth(lineWidth)
        context.setLineCap(.round); context.setLineJoin(.round)
        context.addPath(bubblePath); context.strokePath()
        context.setFillColor(ink)
        context.addPath(sparklePath); context.fillPath()
    }
    private static func svgPath(_ segments: [Segment]) -> String {
        func values(_ numbers: CGFloat...) -> String { numbers.map { String(format: "%g", Double($0)) }.joined(separator: " ") }
        return segments.map { segment in
            switch segment {
            case let .move(x, y): return "M" + values(x, y)
            case let .line(x, y): return "L" + values(x, y)
            case let .curve(x1, y1, x2, y2, x, y): return "C" + values(x1, y1, x2, y2, x, y)
            case .close: return "Z"
            }
        }.joined(separator: "")
    }
    static var svg: String {
        """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" fill="none">
          <title>Talk Zero</title>
          <rect x="64" y="64" width="896" height="896" rx="236" fill="#F5CC40"/>
          <path d="\(svgPath(bubble))" stroke="#302710" stroke-width="36" stroke-linecap="round" stroke-linejoin="round"/>
          <path d="\(svgPath(sparkle))" fill="#302710"/>
        </svg>

        """
    }
}
