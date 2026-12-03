import Foundation
import UniformTypeIdentifiers

enum OutputFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case jpg = "JPG", png = "PNG", heic = "HEIC", pdf = "PDF"
    case tiff = "TIFF", gif = "GIF", bmp = "BMP"

    var id: String { rawValue }
    var ext: String { rawValue.lowercased() }
    var usesQuality: Bool { self == .jpg || self == .heic || self == .pdf }
    var keepsAlpha: Bool { self == .png || self == .tiff }
    var savesToPhotos: Bool { self != .pdf && self != .bmp }
    var type: UTType {
        switch self {
        case .jpg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        case .pdf: return .pdf
        case .tiff: return .tiff
        case .gif: return .gif
        case .bmp: return .bmp
        }
    }
}

enum FileNaming: String, CaseIterable, Codable, Identifiable, Sendable {
    case original, prefix, sequence
    var id: String { rawValue }
}

struct ConversionOptions: Codable, Equatable, Sendable {
    var format: OutputFormat = .jpg
    var quality = 90
    var stripLocation = true
    var longestEdge: Int?
    var background: UInt32 = 0xFFFFFF
    var naming: FileNaming = .original
    var prefix = "Image"

    var code: String { "IMGC1:\(format.rawValue):\(quality)" }

    mutating func apply(_ preset: FormatPreset) {
        format = preset.format
        quality = preset.quality
    }
}

struct FormatPreset: Equatable {
    let format: OutputFormat
    let quality: Int

    init?(code: String) {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.utf8.count <= 16 else { return nil }
        let fields = cleaned.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3, fields[0] == "IMGC1",
              let format = OutputFormat(rawValue: String(fields[1])),
              let quality = Int(fields[2]), (50...100).contains(quality),
              String(quality) == fields[2] else { return nil }
        self.format = format
        self.quality = quality
    }
}

enum ConversionIssue: String, Error, Codable, Sendable {
    case unavailable, unsupported, corrupted, memory, space, encoding, cancelled

    static func from(_ error: Error, fallback: Self = .encoding) -> Self {
        if error is CancellationError { return .cancelled }
        if let issue = error as? Self { return issue }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileWriteOutOfSpaceError { return .space }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(POSIXErrorCode.ENOSPC.rawValue) { return .space }
        return fallback
    }
}

enum ImageNote: String, Codable, Sendable {
    case live, firstFrame, hdrSDR, hdrRetained, composited, maybeLocation
}

struct ConvertedItem: Identifiable, Codable, Sendable {
    let id: UUID
    let order: Int
    var name: String
    var inputFormat: String?
    var inputBytes: Int64?
    var path: String?
    var outputBytes: Int64?
    var width: Int?
    var height: Int?
    var captureTime: String?
    var notes: [ImageNote] = []
    var issue: ConversionIssue?

    var succeeded: Bool { path != nil && issue == nil }
}

struct ConversionBatch: Identifiable, Codable, Sendable {
    let id: UUID
    let date: Date
    let options: ConversionOptions
    var items: [ConvertedItem]
    var pdfPath: String?
    var pdfBytes: Int64?
    var pdfIssue: ConversionIssue?
    var skippedConfirmed = false

    var successes: [ConvertedItem] { items.filter(\.succeeded) }
    var failureCount: Int { items.filter { $0.issue != nil && $0.issue != .cancelled }.count }
    var cancelledCount: Int { items.filter { $0.issue == .cancelled }.count }
    var outputPaths: [String] {
        if options.format == .pdf { return pdfPath.map { [$0] } ?? [] }
        return successes.compactMap(\.path)
    }
}

enum BatchNames {
    static func key(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }

    static func stem(_ name: String) -> String {
        let base = (name as NSString).lastPathComponent as NSString
        let cleaned = base.deletingPathExtension
            .replacingOccurrences(of: #"[/\\:\p{Cc}]"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        return cleaned.isEmpty ? "Image" : String(cleaned.prefix(56))
    }

    static func make(_ item: ConvertedItem, options: ConversionOptions, reserved: inout Set<String>) -> String {
        let stem: String
        switch options.naming {
        case .original: stem = Self.stem(item.name)
        case .prefix: stem = Self.stem(options.prefix) + "_" + String(item.order + 1)
        case .sequence: stem = String(format: "%03d", item.order + 1)
        }
        let ext = options.format == .pdf ? "jpg" : options.format.ext
        var number = 1
        var name = stem + "." + ext
        while !reserved.insert(key(name)).inserted {
            number += 1
            name = stem + "_" + String(number) + "." + ext
        }
        return name
    }
}

enum LocalFiles {
    static func bytes(_ url: URL) throws -> Int64 {
        Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
    }

    static func copy(_ url: URL, to folder: URL, name: String? = nil) throws -> URL {
        guard url.isFileURL else { throw ConversionIssue.unavailable }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var coordinatorError: NSError?
        var result: Result<URL, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readable in
            result = Result {
                guard try readable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw ConversionIssue.unsupported
                }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let safeName = URL(fileURLWithPath: name ?? url.lastPathComponent).lastPathComponent
                let target = folder.appendingPathComponent(safeName.isEmpty || [".", ".."].contains(safeName)
                                                          ? "Image" : safeName)
                try FileManager.default.copyItem(at: readable, to: target)
                return target
            }
        }
        if let coordinatorError { throw coordinatorError }
        guard let result else { throw ConversionIssue.unavailable }
        return try result.get()
    }
}
