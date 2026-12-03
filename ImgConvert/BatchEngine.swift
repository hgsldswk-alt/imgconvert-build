import CoreGraphics
import CoreTransferable
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct PhotoTransfer: Transferable, Sendable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("ImgConvertTransfers").appendingPathComponent(UUID().uuidString)
            return try Self(url: LocalFiles.copy(received.file, to: folder))
        }
    }
}

struct ConversionInput: Identifiable, Sendable {
    enum Origin: Sendable {
        case photo(PhotosPickerItem)
        case file(URL, Data?)
        case staged(URL, live: Bool)
        case failed(ConversionIssue)
        #if DEBUG
        case retryFixture(URL)
        #endif
    }

    var id = UUID()
    var name: String
    var origin: Origin

    var importIssue: ConversionIssue? {
        if case .failed(let issue) = origin { return issue }
        return nil
    }

    func read(to directory: URL, retry: Bool) async throws -> (URL, Bool) {
        try Task.checkCancellation()
        switch origin {
        case .photo(let item):
            let live = item.supportedContentTypes.contains { $0.conforms(to: .livePhoto) }
            guard let transfer = try await item.loadTransferable(type: PhotoTransfer.self) else {
                throw ConversionIssue.unavailable
            }
            return (transfer.url, live)
        case let .file(url, bookmark):
            var accessibleURL = url
            if let bookmark {
                var stale = false
                if let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI],
                                           relativeTo: nil, bookmarkDataIsStale: &stale) { accessibleURL = resolved }
            }
            return (try LocalFiles.copy(accessibleURL, to: directory), false)
        case let .staged(url, live): return (url, live)
        case .failed(let issue): throw issue
        #if DEBUG
        case .retryFixture(let url):
            guard retry else { throw ConversionIssue.unavailable }
            return (url, false)
        #endif
        }
    }
}

struct WorkProgress: Sendable {
    enum Stage: Sendable, Equatable { case reading, encoding, pdf }
    var done: Int
    var total: Int
    var current: String
    var stage: Stage
}

enum BatchEngine {
    static func process(_ previous: ConversionBatch, inputs: [ConversionInput], directory: URL,
                        retry: Bool, progress: @Sendable (WorkProgress) async -> Void) async -> ConversionBatch {
        var batch = previous
        let selected = batch.items.indices.filter { index in
            retry ? batch.items[index].issue != nil && batch.items[index].issue != .cancelled : true
        }
        let files = FileManager.default
        do { try files.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch {
            for index in selected { batch.items[index].issue = .from(error) }
            return batch
        }
        let sourceDir = files.temporaryDirectory.appendingPathComponent("ImgConvert-\(batch.id.uuidString)")
        defer { try? files.removeItem(at: sourceDir) }
        var reserved = Set(batch.items.compactMap { $0.path.map(BatchNames.key) })
        for (offset, index) in selected.enumerated() {
            var item = batch.items[index]
            if Task.isCancelled {
                if !retry { batch.items[index].issue = .cancelled }
                continue
            }
            let slot = sourceDir.appendingPathComponent(item.id.uuidString)
            await progress(WorkProgress(done: offset, total: selected.count, current: item.name, stage: .reading))
            do {
                let (url, live) = try await inputs[index].read(to: slot, retry: retry)
                defer {
                    try? files.removeItem(at: slot)
                    if case .photo = inputs[index].origin { try? files.removeItem(at: url.deletingLastPathComponent()) }
                }
                try Task.checkCancellation()
                item.name = url.lastPathComponent
                item.inputBytes = try? LocalFiles.bytes(url)
                item.notes = []
                item.issue = nil
                await progress(WorkProgress(done: offset, total: selected.count, current: item.name, stage: .encoding))
                try autoreleasepool {
                    let source = try ImageConverter.inspect(url)
                    let name = BatchNames.make(item, options: batch.options, reserved: &reserved)
                    let destination = directory.appendingPathComponent(name)
                    do {
                        try ImageConverter.write(source, sourceURL: url, to: destination,
                                                 options: batch.options, isLive: live, item: &item)
                        item.path = name
                    } catch {
                        reserved.remove(BatchNames.key(name))
                        throw error
                    }
                }
            } catch {
                let fallback: ConversionIssue = item.inputFormat == nil ? .unavailable : .encoding
                if !retry || !Task.isCancelled { item.issue = Task.isCancelled ? .cancelled : .from(error, fallback: fallback) }
                else { item = previous.items[index] }
            }
            batch.items[index] = item
            await progress(WorkProgress(done: offset + 1, total: selected.count, current: item.name, stage: .encoding))
        }
        return batch
    }

    static func writePDF(_ batch: ConversionBatch, in directory: URL,
                         progress: @Sendable (WorkProgress) async -> Void) async throws -> (String, Int64) {
        let images = batch.successes.sorted { $0.order < $1.order }
        let date = batch.date.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let stem: String
        switch batch.options.naming {
        case .original: stem = "Images-" + date
        case .prefix: stem = BatchNames.stem(batch.options.prefix) + "-" + date
        case .sequence: stem = "001"
        }
        let files = FileManager.default
        var path = stem + ".pdf"
        var revision = 1
        while files.fileExists(atPath: directory.appendingPathComponent(path).path) {
            revision += 1
            path = "\(stem)_\(revision).pdf"
        }
        let target = directory.appendingPathComponent(path)
        let staging = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? files.removeItem(at: staging) }

        let pages = try images.map { item -> PDFWriter.PageItem in
            guard let name = item.path, let width = item.width, let height = item.height else {
                throw ConversionIssue.corrupted
            }
            return PDFWriter.PageItem(jpeg: directory.appendingPathComponent(name), width: width, height: height)
        }
        try await PDFWriter.write(pages, to: staging) { index in
            try Task.checkCancellation()
            await progress(WorkProgress(done: index, total: images.count, current: images[index].name, stage: .pdf))
        }
        let bytes = try LocalFiles.bytes(staging)
        try Task.checkCancellation()
        try files.moveItem(at: staging, to: target)
        await progress(WorkProgress(done: images.count, total: images.count, current: path, stage: .pdf))
        return (path, bytes)
    }
}
