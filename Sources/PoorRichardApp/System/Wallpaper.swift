import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// The blurred picture behind the lock screen.
@MainActor enum Wallpaper {
    private static var cache: [URL: NSImage] = [:]

    /// For a video wallpaper, macOS gives the default desktop picture. That is good enough for a blurred background.
    static func blurred(for screen: NSScreen) -> NSImage? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        if let image = cache[url] { return image }
        // A small picture is sufficient, because the blur removes all details.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640,
              ] as CFDictionary) else { return nil }
        let input = CIImage(cgImage: small)
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = input.clampedToExtent()
        blur.radius = 24
        guard let output = blur.outputImage, let result = CIContext().createCGImage(output, from: input.extent) else { return nil }
        let image = NSImage(cgImage: result, size: input.extent.size)
        cache[url] = image
        return image
    }
}
