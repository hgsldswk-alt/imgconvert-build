import CoreGraphics
import Foundation

enum PDFWriter {
    struct PageItem {
        let jpeg: URL
        let width: Int
        let height: Int

        var size: (Int, Int) {
            let scale = min(1, 1440 / Double(max(width, height)))
            return (max(1, Int((Double(width) * scale).rounded())),
                    max(1, Int((Double(height) * scale).rounded())))
        }
    }

    static func write(_ pages: [PageItem], to url: URL, beforePage: (Int) async throws -> Void) async throws {
        guard !pages.isEmpty,
              let color = CGColorSpace(name: CGColorSpace.sRGB),
              let colorData = color.copyICCData() else { throw ConversionIssue.encoding }
        let profile = colorData as Data
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw ImageConverter.writeFailure(at: url)
        }
        let file = try FileHandle(forWritingTo: url)
        var isOpen = true
        defer { if isOpen { try? file.close() } }

        let offsets = try await writeObjects(pages, profile: profile, to: file, beforePage: beforePage)
        let start = try file.offset()
        try put("xref\n0 \(offsets.count + 1)\n0000000000 65535 f \n", into: file)
        for offset in offsets {
            guard offset < 10_000_000_000 else { throw ConversionIssue.encoding }
            try put(String(format: "%010llu 00000 n \n", offset), into: file)
        }
        try put("trailer\n<< /Size \(offsets.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n", into: file)
        try file.close()
        isOpen = false
        try Task.checkCancellation()
        guard let document = CGPDFDocument(url as CFURL), document.numberOfPages == pages.count else {
            throw ConversionIssue.encoding
        }
        for (index, page) in pages.enumerated() {
            let (width, height) = page.size
            guard let box = document.page(at: index + 1)?.getBoxRect(.mediaBox),
                  box.width == CGFloat(width), box.height == CGFloat(height) else { throw ConversionIssue.encoding }
        }
    }

    private static func writeObjects(_ pages: [PageItem], profile: Data, to file: FileHandle,
                                     beforePage: (Int) async throws -> Void) async throws -> [UInt64] {
        var offsets: [UInt64] = []
        func object(_ body: String) throws {
            offsets.append(try file.offset())
            try put("\(offsets.count) 0 obj\n\(body)", into: file)
        }
        try put("%PDF-1.4\n", into: file)
        try file.write(contentsOf: Data([0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]))
        try object("<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
        let children = pages.indices.map { "\(4 + $0 * 3) 0 R" }.joined(separator: " ")
        try object("<< /Type /Pages /Count \(pages.count) /Kids [\(children)] >>\nendobj\n")
        try object("<< /N 3 /Alternate /DeviceRGB /Length \(profile.count) >>\nstream\n")
        try file.write(contentsOf: profile)
        try put("\nendstream\nendobj\n", into: file)

        for (index, page) in pages.enumerated() {
            try await beforePage(index)
            let pageID = 4 + index * 3
            let (width, height) = page.size
            try object("""
                << /Type /Page /Parent 2 0 R /MediaBox [0 0 \(width) \(height)]
                /Resources << /XObject << /Photo \(pageID + 2) 0 R >> >> /Contents \(pageID + 1) 0 R >>
                endobj

                """)
            let paint = "q\n\(width) 0 0 \(height) 0 0 cm\n/Photo Do\nQ\n"
            try object("<< /Length \(paint.utf8.count) >>\nstream\n\(paint)endstream\nendobj\n")
            let bytes = try LocalFiles.bytes(page.jpeg)
            try object("""
                << /Type /XObject /Subtype /Image /Width \(page.width) /Height \(page.height)
                /ColorSpace [/ICCBased 3 0 R] /BitsPerComponent 8 /Filter /DCTDecode /Length \(bytes) >>
                stream

                """)
            let jpeg = try FileHandle(forReadingFrom: page.jpeg)
            defer { try? jpeg.close() }
            var consumed: Int64 = 0
            while let block = try autoreleasepool(invoking: { try jpeg.read(upToCount: 64 * 1024) }), !block.isEmpty {
                try Task.checkCancellation()
                try file.write(contentsOf: block)
                consumed += Int64(block.count)
            }
            guard consumed == bytes, consumed > 0 else { throw ConversionIssue.corrupted }
            try put("\nendstream\nendobj\n", into: file)
        }
        return offsets
    }

    private static func put(_ string: String, into file: FileHandle) throws {
        try file.write(contentsOf: Data(string.utf8))
    }
}
