import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageConverter {
    private static let supported: Set<String> = [
        "public.jpeg", "public.png", "public.heic", "public.heif", "org.webmproject.webp",
        "public.tiff", "com.compuserve.gif", "com.microsoft.bmp", "com.microsoft.ico",
        "com.truevision.tga-image", "public.jpeg-2000", "public.avif", "com.adobe.raw-image"
    ]
    private static let labels: [String: String] = [
        "public.jpeg": "JPG", "public.png": "PNG", "public.heic": "HEIC", "public.heif": "HEIF",
        "org.webmproject.webp": "WEBP", "public.tiff": "TIFF", "com.compuserve.gif": "GIF",
        "com.microsoft.bmp": "BMP", "com.microsoft.ico": "ICO", "com.truevision.tga-image": "TGA",
        "public.jpeg-2000": "JP2", "public.avif": "AVIF", "com.adobe.raw-image": "DNG",
    ]

    static func accepts(_ uti: String) -> Bool {
        supported.contains(uti) || (UTType(uti)?.conforms(to: .rawImage) ?? false)
    }
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let pixelLimit: Double = 16_000_000

    struct Source {
        let image: CGImageSource
        let index: Int
        let type: String
        let label: String
        let properties: [String: Any]
        let bytes: Int64
        let width: Int
        let height: Int

        var captureTime: String? {
            let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
            let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
            let png = properties[kCGImagePropertyPNGDictionary as String] as? [String: Any]
            return exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String
                ?? tiff?[kCGImagePropertyTIFFDateTime as String] as? String
                ?? png?[kCGImagePropertyPNGCreationTime as String] as? String
        }

        var hasGainMap: Bool {
            CGImageSourceCopyAuxiliaryDataInfoAtIndex(image, index, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
        }

        var isHDR: Bool {
            let profile = (properties[kCGImagePropertyProfileName as String] as? String ?? "").lowercased()
            return hasGainMap || profile.contains("hlg") || profile.contains("pq")
                || profile.contains("2100") || profile.contains("st 2084")
        }
    }

    static func inspect(_ url: URL) throws -> Source {
        let bytes = try LocalFiles.bytes(url)
        guard let image = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw ConversionIssue.corrupted }
        guard let uti = CGImageSourceGetType(image) as String? else { throw ConversionIssue.corrupted }
        guard accepts(uti) else { throw ConversionIssue.unsupported }
        let index = uti == "public.heic" || uti == "public.heif" ? CGImageSourceGetPrimaryImageIndex(image) : 0
        guard bytes > 0, index < CGImageSourceGetCount(image),
              let props = CGImageSourceCopyPropertiesAtIndex(image, index, nil) as? [String: Any],
              let width = props[kCGImagePropertyPixelWidth as String] as? Int, width > 0,
              let height = props[kCGImagePropertyPixelHeight as String] as? Int, height > 0 else {
            throw ConversionIssue.corrupted
        }
        let label = labels[uti] ?? (UTType(uti)?.preferredFilenameExtension?.uppercased() ?? uti)
        return Source(image: image, index: index, type: uti, label: label, properties: props,
                      bytes: bytes, width: width, height: height)
    }

    static func write(_ source: Source, sourceURL: URL, to destination: URL,
                      options: ConversionOptions, isLive: Bool, item: inout ConvertedItem) throws {
        item.inputBytes = source.bytes
        item.inputFormat = source.label
        item.captureTime = source.captureTime
        if isLive { item.notes.append(.live) }
        if source.type == "org.webmproject.webp", CGImageSourceGetCount(source.image) > 1 {
            item.notes.append(.firstFrame)
        }
        if !options.stripLocation { item.notes.append(.maybeLocation) }

        let maxEdge = min(max(source.width, source.height), options.longestEdge ?? Int.max)
        let ratio = Double(maxEdge) / Double(max(source.width, source.height))
        guard Double(source.width) * Double(source.height) * ratio * ratio <= pixelLimit else {
            throw ConversionIssue.memory
        }

        let fileManager = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: staging) }
        let target = options.format == .pdf ? OutputFormat.jpg : options.format
        let hdr = source.isHDR
        var size: (Int, Int)?
        if hdr, target == .heic, source.properties[kCGImagePropertyHasAlpha as String] as? Bool != true,
           options.stripLocation || source.properties[kCGImagePropertyGPSDictionary as String] == nil {
            size = try? writeHDR(sourceURL, source: source, maxEdge: maxEdge, options: options, to: staging)
            if size != nil { item.notes.append(.hdrRetained) }
            else { try? fileManager.removeItem(at: staging) }
        }
        if size == nil {
            let decoded = try decode(source, url: sourceURL, maxEdge: maxEdge, hdr: hdr)
            let alpha = visualAlpha(decoded)
            if target == .heic && alpha {
                size = try? encodingAlphaHEIC(decoded, source: source, options: options, to: staging)
                if size == nil { try? fileManager.removeItem(at: staging) }
            }
            if size == nil {
                let flatten = !target.keepsAlpha
                let normalized = try normalize(decoded, flatten: flatten, background: options.background)
                if alpha && flatten { item.notes.append(.composited) }
                try encode(normalized, as: target, options: options, source: source, to: staging)
                size = (normalized.width, normalized.height)
            }
            if hdr { item.notes.append(.hdrSDR) }
        }
        guard let (width, height) = size else { throw ConversionIssue.encoding }
        try Task.checkCancellation()
        let ready = try inspect(staging)
        guard ready.type == target.type.identifier, ready.width == width, ready.height == height,
              CGImageSourceGetStatusAtIndex(ready.image, ready.index) == .statusComplete else {
            throw ConversionIssue.encoding
        }
        try fileManager.moveItem(at: staging, to: destination)
        item.width = width
        item.height = height
        item.outputBytes = ready.bytes
    }

    private static func decode(_ source: Source, url: URL, maxEdge: Int, hdr: Bool) throws -> CGImage {
        if hdr && !source.hasGainMap,
           let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true, .toneMapHDRtoSDR: true]) {
            let scale = CGFloat(maxEdge) / max(image.extent.width, image.extent.height)
            let resized = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            if let output = CIContext(options: [.cacheIntermediates: false])
                .createCGImage(resized, from: resized.extent.integral,
                                                      format: .RGBA8, colorSpace: sRGB) {
                return output
            }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source.image, source.index, options as CFDictionary)
        else { throw ConversionIssue.corrupted }
        return image
    }

    static func visualAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly: return true
        default: return false
        }
    }

    static func normalize(_ image: CGImage, flatten: Bool, background: UInt32) throws -> CGImage {
        let alpha = flatten ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.premultipliedLast
        guard let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                                      bitmapInfo: alpha.rawValue) else { throw ConversionIssue.memory }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if flatten {
            let red = CGFloat((background >> 16) & 255) / 255
            let green = CGFloat((background >> 8) & 255) / 255
            let blue = CGFloat(background & 255) / 255
            context.setFillColor(CGColor(colorSpace: sRGB, components: [red, green, blue, 1])!)
            context.fill(rect)
        } else {
            context.clear(rect)
        }
        context.draw(image, in: rect)
        guard let output = context.makeImage() else { throw ConversionIssue.memory }
        return output
    }

    static func metadata(_ source: [String: Any], options: ConversionOptions) -> [String: Any] {
        let allowed = [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal,
                                             kCGImagePropertyExifDateTimeDigitized,
                                             kCGImagePropertyExifSubsecTimeOriginal],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFDateTime]
        ]
        var result: [String: Any] = [kCGImagePropertyOrientation as String: 1]
        for (dictionary, keys) in allowed {
            let name = dictionary as String
            guard let values = source[name] as? [String: Any] else { continue }
            let filtered = options.stripLocation ? values.filter { keys.map { $0 as String }.contains($0.key) }
                : values.filter { !["PixelXDimension", "PixelYDimension", "Orientation"].contains($0.key) }
            if !filtered.isEmpty { result[name] = filtered }
        }
        if !options.stripLocation, let gps = source[kCGImagePropertyGPSDictionary as String] {
            result[kCGImagePropertyGPSDictionary as String] = gps
        }
        return result
    }

    private static func encodingAlphaHEIC(_ sourceImage: CGImage, source: Source, options: ConversionOptions,
                                          to url: URL) throws -> (Int, Int) {
        let image = try normalize(sourceImage, flatten: false, background: options.background)
        try encode(image, as: .heic, options: options, source: source, to: url)
        let check = try inspect(url)
        let thumbnailOptions: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                 kCGImageSourceThumbnailMaxPixelSize: 4]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(check.image, check.index,
                                                                  thumbnailOptions as CFDictionary),
              visualAlpha(thumbnail) else { throw ConversionIssue.encoding }
        return (image.width, image.height)
    }

    private static func encode(_ image: CGImage, as format: OutputFormat, options: ConversionOptions,
                               source: Source, to url: URL) throws {
        var properties = metadata(source.properties, options: options)
        if format.usesQuality { properties[kCGImageDestinationLossyCompressionQuality as String] = Double(options.quality) / 100 }
        if format == .png, let timestamp = source.captureTime {
            properties[kCGImagePropertyPNGDictionary as String] = [kCGImagePropertyPNGCreationTime as String: timestamp]
        }
        guard let encoder = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil)
        else { throw writeFailure(at: url) }
        CGImageDestinationAddImage(encoder, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(encoder) else { throw writeFailure(at: url) }
    }

    private static func writeHDR(_ url: URL, source: Source, maxEdge: Int, options: ConversionOptions,
                                 to target: URL) throws -> (Int, Int) {
        guard let input = CIImage(contentsOf: url, options: [.applyOrientationProperty: true, .expandToHDR: true]),
              let color = CGColorSpace(name: CGColorSpace.itur_2100_PQ), !input.extent.isEmpty else {
            throw ConversionIssue.encoding
        }
        let scale = CGFloat(maxEdge) / max(input.extent.width, input.extent.height)
        let image = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .settingProperties(metadata(source.properties, options: options))
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        try CIContext(options: [.cacheIntermediates: false]).writeHEIF10Representation(of: image, to: target, colorSpace: color,
                                                   options: [quality: Double(options.quality) / 100])
        let output = try inspect(target)
        guard output.isHDR, output.properties[kCGImagePropertyGPSDictionary as String] == nil,
              output.captureTime == source.captureTime else { throw ConversionIssue.encoding }
        return (output.width, output.height)
    }

    static func writeFailure(at url: URL) -> ConversionIssue {
        let waterline: Int64 = 16 * 1024 * 1024
        let capacity = try? url.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return (capacity?.volumeAvailableCapacityForImportantUsage ?? .max) < waterline ? .space : .encoding
    }
}
