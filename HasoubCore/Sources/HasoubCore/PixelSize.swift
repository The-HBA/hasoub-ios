import Foundation

/// Which pixel font to draw a text with, and how large. Each font is drawn on a grid of `dots` per size. Its edges
/// are only sharp when a dot covers a whole number of the screen's own pixels: a 14-dot font at 16 points blurs.
public struct PixelSize: Equatable, Sendable {
    /// The font: 14, 16, 20 or 28 dots.
    public let dots: Int
    /// The screen's pixels one dot covers, in each direction.
    public let pixelsPerDot: Int
    /// The size to ask the font for.
    public let points: Double

    public static let fonts = [14, 16, 20, 28]

    /// The sharp size nearest to `points` on a screen of `scale` pixels per point. Of those within 4% the one with
    /// the finest dots. A dot of one pixel is too thin to read.
    public static func nearest(to points: Double, scale: Double) -> PixelSize {
        let scale = max(1, scale.rounded()), points = max(1, points)
        let most = max(2, Int((points * scale / 14).rounded(.up)) + 1)
        let least = scale < 2 ? 1 : 2
        let all = fonts.flatMap { dots in
            (least...most).map { PixelSize(dots: dots, pixelsPerDot: $0, points: Double(dots * $0) / scale) }
        }
        func off(_ size: PixelSize) -> Double { abs(size.points - points) }
        let close = all.filter { off($0) <= points * 0.04 }
        if let finest = close.min(by: { ($0.pixelsPerDot, off($0)) < ($1.pixelsPerDot, off($1)) }) { return finest }
        return all.min { (off($0), $0.pixelsPerDot) < (off($1), $1.pixelsPerDot) }!
    }
}
