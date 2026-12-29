import SwiftUI
import CoreImage.CIFilterBuiltins

/// Generates and caches a QR code NSImage from a string using CoreImage.
@MainActor
enum QRCode {
    private static let ciContext = CIContext()
    private static var cachedKey: (String, CGFloat)?
    private static var cachedImage: NSImage?

    static func image(from string: String, scale: CGFloat = 8) -> NSImage? {
        if let key = cachedKey, key.0 == string, key.1 == scale, let image = cachedImage {
            return image
        }

        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let output = filter.outputImage?
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
            let cgImage = ciContext.createCGImage(output, from: output.extent) else {
            return nil
        }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: output.extent.width, height: output.extent.height))
        cachedKey = (string, scale)
        cachedImage = image
        return image
    }
}
