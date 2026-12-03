import Foundation

struct InboxEntry: Codable {
    var name: String
    var path: String?
    var issue: ConversionIssue?
    var live: Bool?
}

enum ShareInbox {
    static let folderName = "Share Inbox"
    static let marker = ".imgconvert-inbox-v1"
    static let manifest = "manifest.json"

    static func initialize(in documents: URL) throws -> URL {
        let folder = documents.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let identity = folder.appendingPathComponent(marker)
        if !FileManager.default.fileExists(atPath: identity.path) {
            try Data("ImgConvert Inbox 1".utf8).write(to: identity, options: .atomic)
        }
        return folder
    }

    static func isInbox(_ folder: URL) -> Bool {
        let url = folder.appendingPathComponent(marker)
        return (try? LocalFiles.bytes(url)) == 18
            && (try? String(contentsOf: url, encoding: .utf8)) == "ImgConvert Inbox 1"
    }

    static func entryURL(_ path: String, in folder: URL) -> URL? {
        let fields = path.split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 2, fields.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              Int(fields[0]) != nil else { return nil }
        let url = folder.appendingPathComponent(path)
        guard let attributes = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              url.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/") else {
            return nil
        }
        return url
    }
}
