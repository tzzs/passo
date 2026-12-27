import UIKit
import ImageIO
import UniformTypeIdentifiers

/// Limits shared by the extension writer and the main app queue reader.
enum ShareQueueBounds {
    static let maxPayloadBytes = 4_194_304
    static let maxThumbnailBytes = 524_288
}

/// A transient, orientation-normalized image for local model inference only.
/// Never copy the original photo bytes into persistent tickets or share queues.
enum LocalRecognitionImage {
    static let maxPixelDimension = 1600
    static let maxBytes = 1_048_576

    static func makeData(from image: UIImage) -> Data? {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }

        let ratio = min(1, CGFloat(maxPixelDimension) / max(width, height))
        let size = CGSize(width: max(1, floor(width * ratio)), height: max(1, floor(height * ratio)))
        // preparingThumbnail is expressed in points. Do not request additional
        // device-scale pixels, and refuse an unbounded original-image fallback.
        let sourceScale = max(image.scale, 1)
        let requestedSize = CGSize(width: size.width / sourceScale, height: size.height / sourceScale)
        guard let thumbnail = image.preparingThumbnail(of: requestedSize) else { return nil }

        // Drawing to a fresh 1x canvas normalizes UIImage orientation and
        // discards original metadata (including any location information).
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let normalized = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            thumbnail.draw(in: CGRect(origin: .zero, size: size))
        }

        for quality in [0.85, 0.65, 0.45, 0.25] as [CGFloat] {
            if let data = normalized.jpegData(compressionQuality: quality), isValid(data) { return data }
        }
        return nil
    }

    /// Validate the type and dimensions before a queued image can reach a model.
    /// ImageIO reads properties without allocating an unbounded decoded bitmap.
    static func isValid(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              width <= maxPixelDimension, height <= maxPixelDimension else { return false }
        return true
    }
}
