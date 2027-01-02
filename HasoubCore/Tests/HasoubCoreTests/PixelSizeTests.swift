import XCTest
@testable import HasoubCore

final class PixelSizeTests: XCTestCase {
    func testTheNormalSizesUseTheirOwnFont() {
        for scale in [2.0, 3.0] {
            for size in [16, 20] {
                XCTAssertEqual(PixelSize.nearest(to: Double(size), scale: scale),
                               PixelSize(dots: size, pixelsPerDot: Int(scale), points: Double(size)))
            }
        }
    }

    func testEveryDotCoversWholePixelsAndTheSizeStaysClose() {
        for scale in [1.0, 2.0, 3.0] {
            for tenth in 120...900 {
                let wanted = Double(tenth) / 10
                let size = PixelSize.nearest(to: wanted, scale: scale)
                XCTAssertEqual(size.points * scale, Double(size.dots * size.pixelsPerDot), accuracy: 0.0001)
                XCTAssertTrue(PixelSize.fonts.contains(size.dots))
                XCTAssertGreaterThanOrEqual(size.pixelsPerDot, scale < 2 ? 1 : 2)
                // Every iPhone has 2 or 3 pixels per point; with 1 there are fewer sizes to choose from.
                if scale > 1 {
                    XCTAssertLessThanOrEqual(abs(size.points - wanted), max(2, wanted * 0.13), "\(wanted) at \(scale)")
                }
            }
        }
    }

    func testLargerWishesNeverGiveSmallerLettersByMuch() {
        var last = 0.0
        for points in 12...90 {
            let size = PixelSize.nearest(to: Double(points), scale: 3).points
            XCTAssertGreaterThanOrEqual(size, last - 1, "\(points)")
            last = size
        }
    }

    func testOddInputsGiveASize() {
        XCTAssertGreaterThan(PixelSize.nearest(to: 0, scale: 0).points, 0)
        XCTAssertGreaterThan(PixelSize.nearest(to: -5, scale: 3).points, 0)
    }
}
