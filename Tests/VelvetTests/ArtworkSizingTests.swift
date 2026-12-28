import AppKit
import Testing
@testable import Velvet

struct ArtworkSizingTests {
    @MainActor @Test func episodeArtDecodesAtOneQuarterOfThePreviousPixelCount() throws {
        let source = try #require(CGContext(data: nil, width: 1024, height: 576, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let png = try #require(NSBitmapImageRep(cgImage: source).representation(using: .png, properties: [:]))
        let full = try #require(ArtworkLoader.thumbnail(png))
        let pixels = ArtworkLoader.posterSize(.init(width: 128, height: 72), scale: 2, limit: 512)
        let episode = try #require(ArtworkLoader.thumbnail(png, maxPixelSize: pixels))
        #expect(episode.width == 256 && episode.height == 144)
        #expect(episode.width * episode.height * 4 == full.width * full.height)
    }

    @Test func thumbnailsMatchTheDisplayAndRespectExistingLimits() {
        let episode = CGSize(width: 128, height: 72)
        #expect(ArtworkLoader.posterSize(episode, scale: 1, limit: 512) == 128)
        #expect(ArtworkLoader.posterSize(episode, scale: 2, limit: 512) == 256)
        #expect(ArtworkLoader.posterSize(.init(width: 274, height: 154), scale: 2, limit: 512) == 512)
        #expect(ArtworkLoader.posterSize(.init(width: 660, height: 230), scale: 2, limit: 1320) == 1320)
    }

    @Test func resizingUsesStableStepsAndSkipsEmptyFrames() {
        #expect(ArtworkLoader.posterSize(.zero, scale: 2, limit: 512) == 0)
        for width in [CGFloat(214), 215, 224] {
            #expect(ArtworkLoader.posterSize(.init(width: width, height: 120), scale: 2, limit: 512) == 448)
        }
    }
}
