import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import Vision

enum ScheduleSharingQR {
    static func generatePNG(for text: String) throws -> Data {
        let bytes = Data(try ScheduleSharingCodec.qrText(for: text).utf8)
        let filter = CIFilter.qrCodeGenerator()
        filter.message = bytes
        filter.correctionLevel = "M"
        if bytes.count > 2331 || filter.outputImage == nil {
            filter.correctionLevel = "L"
        }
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
        let messages: [String]
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
            messages = (request.results ?? []).compactMap(\.payloadStringValue)
        } catch {
            // Vision can fail to create an inference context on iOS simulators.
            // Keep image import offline and use the same payload checks below.
            let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                      options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
            messages = (detector?.features(in: CIImage(cgImage: image)) ?? [])
                .compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        }
        let codes = Set(messages.filter { value in
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.hasPrefix(ScheduleSharingCodec.prefix) || text.hasPrefix(ScheduleSharingCodec.compressedPrefix)
                || text.hasPrefix(ScheduleSharingCodec.compactPrefix)
        })
        guard codes.count == 1, let code = codes.first else { throw ScheduleSharingError.qrNotFound }
        return try ScheduleSharingCodec.decode(code)
    }
}
