import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

final class EffectSampleTests: XCTestCase {
    private enum Sample: String, CaseIterable {
        case alpha = "heic-with-alpha"
        case orientation = "exif-orientation-6"
        case large = "8000px-image"
        case text = "fine-text"
        case gradient = "gradient-banding"
        case palette = "indexed-png"

        var input: UTType {
            switch self {
            case .alpha: return .heic
            case .orientation: return .jpeg
            default: return .png
            }
        }

        var output: OutputFormat { self == .alpha || self == .orientation ? .png : .jpg }
        var cap: Int64 { self == .large ? 850_000 : 600_000 }
        var lowPSNR: Double { self == .large ? 22 : (self == .alpha || self == .orientation ? 45 : 26) }
        var inputSize: (Int, Int) { self == .large ? (8000, 1200) : (640, 480) }
        var outputSize: (Int, Int) {
            if self == .orientation { return (480, 640) }
            if self == .large { return (2000, 300) }
            return inputSize
        }
    }

    func testEffectSamples() async throws {
        var evidence = EffectEvidence()
        for sample in Sample.allCases {
            let (width, height) = sample.outputSize
            let target = "\(sample.output.rawValue) \(width)×\(height), ≤ \(sample.cap) B, PSNR ≥ \(Int(sample.lowPSNR)) dB"
                + (sample == .alpha ? ", retains alpha" : "")
            await evidence.sample(sample.rawValue, target: target, test: self) { folder, originalBytes, outputBytes in
                let sourceURL = folder.appendingPathComponent("source.\(try XCTUnwrap(sample.input.preferredFilenameExtension))")
                let destination = folder.appendingPathComponent("output.\(sample.output.ext)")
                try write(sample, to: sourceURL)
                let source = try ImageConverter.inspect(sourceURL)
                originalBytes = try EffectEvidence.size(sourceURL)
                let orientation = source.properties[kCGImagePropertyOrientation as String] as? Int
                let before = try decoded(source, transform: sample == .orientation)
                guard source.width == sample.inputSize.0, source.height == sample.inputSize.1,
                      sample != .orientation || orientation == 6,
                      sample != .alpha || ImageConverter.visualAlpha(before) else { throw FixtureError.properties }
                var item = ConvertedItem(id: UUID(), order: 0, name: sourceURL.lastPathComponent)
                var options = ConversionOptions(format: sample.output, quality: 90)
                if sample == .large { options.longestEdge = 2000 }
                try ImageConverter.write(source, sourceURL: sourceURL, to: destination,
                                         options: options, isLive: false, item: &item)
                let size = try EffectEvidence.size(destination)
                outputBytes = size
                let inspected = try ImageConverter.inspect(destination)
                let after = try decoded(inspected, transform: false)
                let correctFormat = inspected.type == sample.output.type.identifier
                    && after.width == width && after.height == height && item.outputBytes == size
                let correctAlpha = sample != .alpha || ImageConverter.visualAlpha(after)
                let passed = size <= sample.cap && correctFormat && correctAlpha
                return try EffectPixels.comparison(before, after, passed: passed, minimumPSNR: sample.lowPSNR)
            }
        }
        try evidence.finish(self)
    }

    private func decoded(_ source: ImageConverter.Source, transform: Bool) throws -> CGImage {
        if transform {
            return try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source.image, source.index, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(source.width, source.height)
            ] as CFDictionary))
        }
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source.image, source.index, nil))
    }

    private func write(_ sample: Sample, to url: URL) throws {
        if sample == .palette {
            let data = indexedPNG(width: sample.inputSize.0, height: sample.inputSize.1)
            try data.write(to: url)
            guard data[25] == 3 else { throw FixtureError.properties }
            return
        }

        let (width, height) = sample.inputSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = sample != .alpha
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { renderer in
            let context = renderer.cgContext
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            let start = sample == .gradient ? UIColor(white: 0.04, alpha: 1) : UIColor(red: 0.04, green: 0.20, blue: 0.40, alpha: 1)
            let end = sample == .gradient ? UIColor(white: 0.94, alpha: 1) : UIColor(red: 0.92, green: 0.71, blue: 0.32, alpha: 1)
            if sample == .alpha {
                UIColor.systemTeal.withAlphaComponent(0.52).setFill()
                context.fillEllipse(in: bounds.insetBy(dx: 80, dy: 45))
                UIColor.orange.setFill()
                context.fillEllipse(in: bounds.insetBy(dx: 215, dy: 150))
            } else if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                                colors: [start.cgColor, end.cgColor] as CFArray, locations: nil) {
                context.drawLinearGradient(gradient, start: .zero,
                                           end: CGPoint(x: width, y: height / 3), options: [.drawsAfterEndLocation])
            }
            if sample == .orientation || sample == .large {
                UIColor.white.setFill()
                context.fill(CGRect(x: width / 4, y: height / 3, width: width / 3, height: 14))
                UIColor.systemRed.setFill()
                context.fill(CGRect(x: width / 4, y: height / 3, width: 28, height: height / 2))
            }
            if sample == .text {
                for row in 0..<28 {
                    let text = "Fine type \(row)   ABCDEFGHIJKLMNOP   0123456789   AaBbCc"
                    (text as NSString).draw(at: CGPoint(x: 120, y: 34 + row * 14),
                                            withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 7 + CGFloat(row % 4),
                                                                                              weight: .regular),
                                                             .foregroundColor: UIColor.white])
                }
            }
        }
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, sample.input.identifier as CFString, 1, nil))
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.96]
        if sample == .orientation { props[kCGImagePropertyOrientation] = 6 }
        CGImageDestinationAddImage(writer, try XCTUnwrap(image.cgImage), props as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw FixtureError.encode }
    }

    private func indexedPNG(width: Int, height: Int) -> Data {
        func bigEndian(_ number: UInt32) -> Data {
            withUnsafeBytes(of: number.bigEndian) { Data($0) }
        }
        func chunk(_ type: String, _ payload: Data) -> Data {
            var body = Data(type.utf8)
            body.append(payload)
            var crc = UInt32.max
            for byte in body {
                crc ^= UInt32(byte)
                for _ in 0..<8 {
                    crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xEDB88320)
                }
            }
            return bigEndian(UInt32(payload.count)) + body + bigEndian(~crc)
        }
        var raw = Data()
        for y in 0..<height {
            raw.append(0)
            for x in 0..<width { raw.append(UInt8((x / 52 + y / 41) % 4)) }
        }
        var a: UInt32 = 1, b: UInt32 = 0
        for value in raw {
            a = (a + UInt32(value)) % 65_521
            b = (b + a) % 65_521
        }
        var compressed = Data([0x78, 0x01])
        for offset in stride(from: 0, to: raw.count, by: 65_535) {
            let length = UInt16(min(65_535, raw.count - offset))
            let end = offset + Int(length)
            compressed.append(end == raw.count ? 1 : 0)
            withUnsafeBytes(of: length.littleEndian) { compressed.append(contentsOf: $0) }
            withUnsafeBytes(of: (~length).littleEndian) { compressed.append(contentsOf: $0) }
            compressed.append(contentsOf: raw[offset..<end])
        }
        compressed.append(bigEndian(b << 16 | a))
        let header = bigEndian(UInt32(width)) + bigEndian(UInt32(height)) + Data([8, 3, 0, 0, 0])
        let colors = Data([15, 25, 45, 54, 110, 147, 161, 186, 147, 237, 211, 179])
        return Data([137, 80, 78, 71, 13, 10, 26, 10]) + chunk("IHDR", header) + chunk("PLTE", colors)
            + chunk("IDAT", compressed) + chunk("IEND", Data())
    }

    private enum FixtureError: Error { case encode, properties }
}
