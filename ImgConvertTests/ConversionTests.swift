import CoreGraphics
import Foundation
import ImageIO
import XCTest

final class ConversionTests: XCTestCase {
    func testCodesRoundTripAndRejectUntrustedValues() throws {
        for format in OutputFormat.allCases {
            for quality in [50, 90, 100] {
                var options = ConversionOptions()
                options.format = format
                options.quality = quality
                let decoded = try XCTUnwrap(FormatPreset(code: options.code))
                XCTAssertEqual(decoded.format, format)
                XCTAssertEqual(decoded.quality, quality)
            }
        }
        for code in ["", "IMG1:JPG:90", "IMGC1:WEBP:90", "IMGC1:gif:90", "IMGC1:jpg:90", "IMGC1:PNG:+90", "IMGC1:PNG:090",
                     "IMGC1:PDF:49", "IMGC1:HEIC:101", "IMGC1:JPG:90:extra", "IMGC1:PNG:９０", "IMGC1::90"] {
            XCTAssertNil(FormatPreset(code: code), code)
        }
    }

    func testWritesTIFFGIFAndBMP() throws {
        try inDirectory { folder in
            let original = folder.appendingPathComponent("source.png")
            let image = try XCTUnwrap(try bitmap().makeImage())
            try fixture(image, url: original, as: .png)
            let source = try ImageConverter.inspect(original)
            for format in [OutputFormat.tiff, .gif, .bmp] {
                let target = folder.appendingPathComponent("result.\(format.ext)")
                var options = ConversionOptions()
                options.format = format
                var item = sample()
                try ImageConverter.write(source, sourceURL: original, to: target, options: options, isLive: false, item: &item)
                XCTAssertEqual(try ImageConverter.inspect(target).type, format.type.identifier, format.rawValue)
            }
            XCTAssertFalse(OutputFormat.bmp.savesToPhotos)
            XCTAssertTrue(OutputFormat.tiff.keepsAlpha)
        }
    }

    func testTransparentPNGUsesChosenJPEGBackground() throws {
        try inDirectory { folder in
            let original = folder.appendingPathComponent("source.png")
            let target = folder.appendingPathComponent("result.jpg")
            let context = try bitmap()
            let alphaImage = try XCTUnwrap(context.makeImage())
            try fixture(alphaImage, url: original, as: .png)
            var options = ConversionOptions()
            options.background = 0x3090E0
            var item = sample()
            let source = try ImageConverter.inspect(original)
            try ImageConverter.write(source, sourceURL: original, to: target, options: options, isLive: false, item: &item)
            let encoded = try ImageConverter.inspect(target)
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(encoded.image, encoded.index, nil))
            let rgb = try firstPixel(ImageConverter.normalize(image, flatten: false, background: 0))
            for (actual, expected) in zip(rgb, [48, 144, 224]) {
                XCTAssertEqual(Double(actual), Double(expected), accuracy: 5)
            }
            XCTAssertTrue(item.notes.contains(.composited))
            XCTAssertFalse(ImageConverter.visualAlpha(image))
        }
    }

    func testWideGamutActuallyConvertsToSRGB() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try bitmap(space: p3)
        let p3Color = try XCTUnwrap(CGColor(colorSpace: p3, components: [0.72, 0.38, 0.19, 1]))
        context.setFillColor(p3Color)
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let input = try XCTUnwrap(context.makeImage())
        let output = try ImageConverter.normalize(input, flatten: false, background: 0)
        XCTAssertEqual(output.colorSpace?.name, CGColorSpace.sRGB)
        let reference = try XCTUnwrap(p3Color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                       intent: .defaultIntent, options: nil)?.components)
        let actual = try firstPixel(output)
        XCTAssertNotEqual(actual, try firstPixel(input))
        for (channel, expected) in zip(actual, reference) {
            XCTAssertEqual(Double(channel), Double(expected) * 255, accuracy: 4)
        }
    }

    func testEXIFLocationSwitchKeepsCaptureDateAndOriginalBytes() throws {
        try inDirectory { folder in
            let original = folder.appendingPathComponent("origin.jpg")
            let context = try bitmap()
            context.setFillColor(red: 0.2, green: 0.5, blue: 0.7, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
            let date = "2026:11:29 10:12:50"
            let metadata: [CFString: Any] = [
                kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date],
                kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.0, kCGImagePropertyGPSLatitudeRef: "N",
                                                kCGImagePropertyGPSLongitude: 120.0, kCGImagePropertyGPSLongitudeRef: "E"]
            ]
            try fixture(XCTUnwrap(context.makeImage()), url: original, as: .jpg, properties: metadata as CFDictionary)
            let source = try ImageConverter.inspect(original)
            let originalData = try Data(contentsOf: original)
            let gps = kCGImagePropertyGPSDictionary as String
            XCTAssertNotNil(source.properties[gps])
            for shouldStrip in [true, false] {
                var options = ConversionOptions()
                options.stripLocation = shouldStrip
                let target = folder.appendingPathComponent("result-\(shouldStrip).jpg")
                var item = sample()
                try ImageConverter.write(source, sourceURL: original, to: target, options: options, isLive: true, item: &item)
                let result = try ImageConverter.inspect(target)
                XCTAssertEqual(result.captureTime, date)
                XCTAssertEqual(result.properties[gps] == nil, shouldStrip)
                XCTAssertTrue(item.notes.contains(.live))
                XCTAssertEqual(try Data(contentsOf: original), originalData)
            }
        }
    }

    func testOrderedPDFPagesUseInputOrderAndRealSizes() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var items: [ConvertedItem] = []
        for index in [1, 0] {
            var item = ConvertedItem(id: UUID(), order: index, name: "\(index).jpg")
            let image = try XCTUnwrap(bitmap(width: 40 + index * 30, height: 32).makeImage())
            try fixture(image, url: folder.appendingPathComponent(item.name), as: .jpg)
            item.path = item.name
            item.width = 40 + index * 30
            item.height = 32
            items.append(item)
        }
        let options = ConversionOptions(format: .pdf)
        let batch = ConversionBatch(id: UUID(), date: .now, options: options, items: items)
        let (file, count) = try await BatchEngine.writePDF(batch, in: folder) { _ in }
        XCTAssertGreaterThan(count, 0)
        let pdf = try XCTUnwrap(CGPDFDocument(folder.appendingPathComponent(file) as CFURL))
        XCTAssertEqual(pdf.numberOfPages, 2)
        XCTAssertEqual(pdf.page(at: 1)?.getBoxRect(.mediaBox).width, 40)
        XCTAssertEqual(pdf.page(at: 2)?.getBoxRect(.mediaBox).width, 70)
    }

    private func bitmap(width: Int = 32, height: Int = 32,
                        space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!) throws -> CGContext {
        try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    private func firstPixel(_ image: CGImage) throws -> [UInt8] {
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        return Array(data.prefix(3))
    }

    private func sample() -> ConvertedItem { ConvertedItem(id: UUID(), order: 0, name: "origin") }

    private func fixture(_ image: CGImage, url: URL, as format: OutputFormat, properties: CFDictionary? = nil) throws {
        let encoder = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(encoder, image, properties)
        XCTAssertTrue(CGImageDestinationFinalize(encoder))
    }

    private func inDirectory(_ action: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try action(directory)
    }
}
