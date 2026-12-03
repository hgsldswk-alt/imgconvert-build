import Foundation

struct BatchStore {
    let root: URL
    let documents: URL
    private let files = FileManager.default
    private let manifest = "batch.json"
    private let used = ".processed"

    init(testing: Bool = false) {
        let library = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = library.appendingPathComponent(testing ? "ImgConvert-Tests" : "ImgConvert", isDirectory: true)
        documents = files.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    func prepare(reset: Bool) throws {
        if reset, files.fileExists(atPath: root.path) { try files.removeItem(at: root) }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        var directory = root
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try directory.setResourceValues(options)
        for directory in folders() where !files.fileExists(atPath: directory.appendingPathComponent(manifest).path) {
            try? files.removeItem(at: directory)
        }
        let temporary = (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        for url in temporary {
            let name = url.lastPathComponent
            let isRun = name.hasPrefix("ImgConvert-") && UUID(uuidString: String(name.dropFirst(11))) != nil
            if isRun || ["ImgConvertTransfers", "ImgConvertCards", "ImgConvertFixtures"].contains(name) {
                try? files.removeItem(at: url)
            }
        }
    }

    private func folders() -> [URL] {
        (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))?.filter {
            UUID(uuidString: $0.lastPathComponent) != nil
        } ?? []
    }

    func delete(_ id: UUID) throws {
        let location = folder(id)
        if files.fileExists(atPath: location.path) { try files.removeItem(at: location) }
    }

    func save(_ batch: ConversionBatch) throws {
        let data = try JSONEncoder().encode(batch)
        try data.write(to: folder(batch.id).appendingPathComponent(manifest), options: .atomic)
    }

    func archive(preserving active: UUID? = nil, now: Date = .now) -> [ConversionBatch] {
        let batches = folders().compactMap { directory -> ConversionBatch? in
            let url = directory.appendingPathComponent(manifest)
            guard let data = try? Data(contentsOf: url),
                  let batch = try? JSONDecoder().decode(ConversionBatch.self, from: data),
                  directory.lastPathComponent == batch.id.uuidString else { return nil }
            return batch
        }.sorted { $0.date > $1.date }

        var visible: [ConversionBatch] = []
        var bytes: Int64 = 0
        let week: TimeInterval = 7 * 86_400
        let budget: Int64 = 500 * 1024 * 1024
        for batch in batches {
            let path = folder(batch.id)
            let keptFiles = Set(batch.outputPaths + [manifest])
            if batch.id != active,
               let contents = try? files.contentsOfDirectory(at: path, includingPropertiesForKeys: nil) {
                for url in contents where !keptFiles.contains(url.lastPathComponent) { try? files.removeItem(at: url) }
            }
            let contents = (try? files.contentsOfDirectory(at: path, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            let size = contents.reduce(Int64(0)) { $0 + ((try? LocalFiles.bytes($1)) ?? 0) }
            let valid = batch.outputPaths.allSatisfy { name in
                name == URL(fileURLWithPath: name).lastPathComponent
                    && files.fileExists(atPath: path.appendingPathComponent(name).path)
            }
            if (valid && batch.id == active) ||
                (valid && visible.count < 3 && now.timeIntervalSince(batch.date) < week && bytes + size <= budget) {
                visible.append(batch)
                bytes += size
            } else if batch.id != active {
                try? delete(batch.id)
            }
        }
        return visible
    }

    func inbox() throws -> URL {
        var url = try ShareInbox.initialize(in: documents)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }

    func markUsed(_ source: URL) throws {
        try Data().write(to: source.appendingPathComponent(used), options: .atomic)
    }

    func claim(from inbox: URL) throws -> (URL, [ConversionInput])? {
        let keys: Set<URLResourceKey> = [.creationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
        let candidates = try files.contentsOfDirectory(at: inbox, includingPropertiesForKeys: Array(keys),
                                                       options: [.skipsHiddenFiles])
            .filter { url in
                guard UUID(uuidString: url.lastPathComponent) != nil,
                      let values = try? url.resourceValues(forKeys: keys) else { return false }
                return values.isDirectory == true && values.isSymbolicLink != true
            }
            .sorted {
                let left = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let right = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return left < right
            }
        let staging = root.appendingPathComponent("Inbox", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        let expiry = Date.now.addingTimeInterval(-7 * 86_400)
        let old = try files.contentsOfDirectory(at: staging, includingPropertiesForKeys: [.creationDateKey])
        for folder in old {
            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            if created < expiry {
                try? files.removeItem(at: folder)
            } else if !files.fileExists(atPath: folder.appendingPathComponent(used).path),
                      let entries = inboxEntries(folder) {
                return (folder, inboxInputs(entries, in: folder))
            }
        }
        for source in candidates {
            guard let entries = inboxEntries(source) else { continue }
            let target = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try files.moveItem(at: source, to: target)
            return (target, inboxInputs(entries, in: target))
        }
        return nil
    }

    private func inboxEntries(_ source: URL) -> [InboxEntry]? {
        let manifest = source.appendingPathComponent(ShareInbox.manifest)
        guard let properties = try? manifest.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              properties.isRegularFile == true, properties.isSymbolicLink != true,
              let metadataSize = try? LocalFiles.bytes(manifest), (1...100_000).contains(metadataSize),
              let data = try? Data(contentsOf: manifest),
              let entries = try? JSONDecoder().decode([InboxEntry].self, from: data),
              (1...100).contains(entries.count) else { return nil }
        return entries
    }

    private func inboxInputs(_ entries: [InboxEntry], in target: URL) -> [ConversionInput] {
        entries.map { entry -> ConversionInput in
            if let path = entry.path, let file = ShareInbox.entryURL(path, in: target) {
                return ConversionInput(name: entry.name, origin: .staged(file, live: entry.live == true))
            }
            return ConversionInput(name: entry.name, origin: .failed(entry.issue ?? .unavailable))
        }
    }
}
