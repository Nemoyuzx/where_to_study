import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import Vision

enum ScheduleSharingQR {
    static func generatePNG(for text: String) throws -> Data {
        let bytes = Data(text.utf8)
        // A standard version-40 QR code at correction level M holds at most
        // 2331 bytes. The plain-text transfer can carry a larger schedule.
        guard bytes.count <= 2331 else { throw ScheduleSharingError.qrTooLarge }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = bytes
        filter.correctionLevel = "M"
        guard let code = filter.outputImage, !code.extent.isEmpty else { throw ScheduleSharingError.qrTooLarge }
        let bounds = code.extent.insetBy(dx: -4, dy: -4)
        let background = CIImage(color: .white).cropped(to: bounds)
        let scaled = code.composited(over: background).transformed(by: .init(scaleX: 8, y: 8))
        guard let image = CIContext().createCGImage(scaled, from: scaled.extent) else { throw ScheduleSharingError.qrTooLarge }
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw ScheduleSharingError.qrTooLarge
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw ScheduleSharingError.qrTooLarge }
        return data as Data
    }

    static func readPayload(from data: Data) throws -> SharedSchedulePayload {
        guard data.count <= 32 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2500
              ] as CFDictionary) else { throw ScheduleSharingError.unreadableFile }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image).perform([request])
        let codes = Set((request.results ?? []).compactMap(\.payloadStringValue)
            .filter { $0.hasPrefix(ScheduleSharingCodec.prefix) })
        guard codes.count == 1, let code = codes.first else { throw ScheduleSharingError.qrNotFound }
        return try ScheduleSharingCodec.decode(code)
    }
}
