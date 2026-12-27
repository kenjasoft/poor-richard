import Foundation
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

enum PictureFile {
    static let largestSide = 3_840

    /// Makes a picture smaller if necessary, removes its transparency, and saves it as HEIC.
    static func save(_ data: Data, id: String, in folder: URL) throws -> Picture {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: largestSide,
              ] as CFDictionary), let flat = flatten(image) else { throw ContentError.badPicture }
        let name = SHA256.hash(data: Data(id.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined() + ".heic"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        guard let target = CGImageDestinationCreateWithURL(file as CFURL, UTType.heic.identifier as CFString, 1, nil) else { throw ContentError.badPicture }
        CGImageDestinationAddImage(target, flat, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw ContentError.badPicture }
        return Picture(file: name, width: flat.width, height: flat.height)
    }

    /// A drawing with a transparent background is not visible in dark mode, so it gets a white one.
    private static func flatten(_ image: CGImage) -> CGImage? {
        guard ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) || image.colorSpace?.model != .rgb else { return image }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(area)
        context.draw(image, in: area)
        return context.makeImage()
    }
}
