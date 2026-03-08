import AppKit

enum ImageUtilities {
    /// Load an image from a file URL, resize to fit within maxDimension, return PNG data
    static func loadAndResize(from url: URL, maxDimension: CGFloat = 128) -> Data? {
        guard let image = NSImage(contentsOf: url) else { return nil }
        return resizeAndEncode(image: image, maxDimension: maxDimension)
    }

    /// Resize an NSImage to fit within maxDimension (never upscale), return PNG data
    static func resizeAndEncode(image: NSImage, maxDimension: CGFloat = 128) -> Data? {
        let originalSize = image.size
        guard originalSize.width > 0, originalSize.height > 0 else { return nil }

        // Compute scale factor (never upscale)
        let maxSide = max(originalSize.width, originalSize.height)
        let scale = maxSide > maxDimension ? maxDimension / maxSide : 1.0
        let newSize = NSSize(
            width: round(originalSize.width * scale),
            height: round(originalSize.height * scale)
        )

        // Draw into new image
        let resized = NSImage(size: newSize)
        resized.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: NSRect(origin: .zero, size: newSize),
            from: NSRect(origin: .zero, size: originalSize),
            operation: .copy,
            fraction: 1.0
        )
        resized.unlockFocus()

        // Convert to PNG data
        guard let tiffData = resized.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:])
        else { return nil }

        return pngData
    }
}
