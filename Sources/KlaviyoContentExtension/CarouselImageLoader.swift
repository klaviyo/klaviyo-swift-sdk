//
//  CarouselImageLoader.swift
//

import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// Decodes a card image from its attachment file at the size the card shows it, center-cropped to
/// ``CarouselLayout/imageAspectRatio``, so every card is the same shape and the extension doesn't
/// hold a full-resolution decode in its limited memory. The decode's longest side never exceeds
/// ``maxDecodePixelSize``.
enum CarouselImageLoader {
    /// Pixel width used when the card width isn't known yet (the view has no bounds).
    static let fallbackPixelWidth: CGFloat = 1200
    /// Largest pixel width decoded, whatever the card width and screen scale.
    static let maxPixelWidth: CGFloat = 2400
    /// Largest pixel size, on its longest side, that a source is decoded to.
    ///
    /// Cropping a very tall or wide source (say 1170x20000) to the card ratio needs only a slice of it,
    /// but ImageIO bounds the decode by the longest side, so covering the card would otherwise decode
    /// the whole image at full size. This bounds that decode, at the cost of a softer crop for such
    /// extreme aspect ratios. Normal images are unaffected.
    static let maxDecodePixelSize: CGFloat = 4096

    /// The pixel size to decode a card image at: the card's width on screen, at 2:1.
    ///
    /// - Parameters:
    ///   - points: The card width in points; 0 or less uses ``fallbackPixelWidth``
    ///   - displayScale: The screen scale; 0 or less (a view not yet in a window) uses the main screen's
    static func pixelSize(forCardWidth points: CGFloat, displayScale: CGFloat) -> CGSize {
        let scale = displayScale > 0 ? displayScale : UIScreen.main.scale
        let width = points > 0 ? min((points * scale).rounded(), maxPixelWidth) : fallbackPixelWidth
        return CGSize(width: width, height: (width * CarouselLayout.imageAspectRatio).rounded())
    }

    /// Decodes the image at `url`, downsampled and center-cropped to fit `pixelSize`.
    ///
    /// Never upscales: a source smaller than `pixelSize` is cropped at its own resolution. The decode
    /// is also capped at ``maxDecodePixelSize`` on its longest side. The image is fully decoded on
    /// return, so call this off the main thread.
    ///
    /// - Parameters:
    ///   - url: The attachment file. It lives outside the extension's sandbox, so the whole decode
    ///     runs inside security-scoped access; ImageIO reads the file lazily until then.
    ///   - pixelSize: The largest size to decode to, at the card's ratio
    ///   - scale: The returned image's scale, so its point size matches the card
    /// - Returns: `nil` when the file is missing or isn't an image
    static func image(at url: URL, pixelSize: CGSize, scale: CGFloat) -> UIImage? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              let sourceSize = orientedPixelSize(of: source),
              let thumbnail = thumbnail(of: source, sourceSize: sourceSize, covering: pixelSize),
              let cropped = centerCrop(thumbnail) else {
            return nil
        }
        return UIImage(cgImage: cropped, scale: scale > 0 ? scale : 1, orientation: .up)
    }

    /// The `kCGImageSourceThumbnailMaxPixelSize` to decode with: the longest side of the source scaled
    /// just far enough that a `target`-shaped crop of it covers `target`, never upscaling and never
    /// more than ``maxDecodePixelSize``.
    ///
    /// `kCGImageSourceThumbnailMaxPixelSize` bounds the longest side, not the side the crop needs, so it's
    /// derived from the crop-covering scale. Passing `target.width` would shrink a portrait source until
    /// its width is `target.width` *as its height*, and the crop would come out far too small.
    static func decodeMaxPixelSize(sourceSize: CGSize, target: CGSize) -> CGFloat {
        let coverScale = min(1, max(target.width / sourceSize.width, target.height / sourceSize.height))
        return min(ceil(max(sourceSize.width, sourceSize.height) * coverScale), maxDecodePixelSize)
    }

    // MARK: - Private Methods

    /// The source's pixel size as displayed, with width and height swapped for the EXIF orientations
    /// that rotate by 90° (5–8), since the thumbnail is created with that rotation applied.
    private static func orientedPixelSize(of source: CGImageSource) -> CGSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else {
            return nil
        }
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        let rotated = (5...8).contains(orientation)
        return rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// A decoded thumbnail just large enough that a `target`-shaped crop of it covers `target`.
    /// The size is bounded by ``decodeMaxPixelSize(sourceSize:target:)``.
    private static func thumbnail(of source: CGImageSource, sourceSize: CGSize, covering target: CGSize) -> CGImage? {
        let maxPixelSize = decodeMaxPixelSize(sourceSize: sourceSize, target: target)
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            // Decode now, on this queue, instead of lazily on the main thread at draw time.
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// The centered region of `image` at the card ratio, copied into its own bitmap.
    ///
    /// The crop box comes from the thumbnail's actual size, since ImageIO can round it a pixel away from
    /// the requested size. The copy frees the thumbnail; `CGImage.cropping(to:)` would keep it alive.
    ///
    /// An image too small for a whole-pixel crop (1×1 crops to 1×0) comes back uncropped so it still
    /// displays. `CarouselCardView` fills and clips it to the card.
    private static func centerCrop(_ image: CGImage) -> CGImage? {
        let ratio = CarouselLayout.imageAspectRatio
        let width = min(CGFloat(image.width), (CGFloat(image.height) / ratio).rounded(.down))
        let height = (width * ratio).rounded(.down)
        guard width >= 1, height >= 1 else { return image }
        let origin = CGPoint(
            x: ((CGFloat(image.width) - width) / 2).rounded(.down),
            y: ((CGFloat(image.height) - height) / 2).rounded(.down)
        )

        guard let space = rgbColorSpace(of: image), let context = CGContext(
            data: nil,
            width: Int(width),
            height: Int(height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return nil
        }
        // Core Graphics' origin is bottom-left, so the image is offset down by its bottom margin, which
        // equals the top margin give or take the rounding above.
        let bottomMargin = CGFloat(image.height) - height - origin.y
        context.draw(
            image,
            in: CGRect(x: -origin.x, y: -bottomMargin, width: CGFloat(image.width), height: CGFloat(image.height))
        )
        return context.makeImage()
    }

    /// The image's own colour space when it's RGB, so wide-gamut (Display P3) photos keep their colours,
    /// otherwise sRGB. Grayscale and CMYK sources are converted to it as they're drawn.
    private static func rgbColorSpace(of image: CGImage) -> CGColorSpace? {
        if let space = image.colorSpace, space.model == .rgb { return space }
        return CGColorSpace(name: CGColorSpace.sRGB)
    }
}
