import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController, UIDocumentPickerDelegate {
    private let status = UILabel()
    private let progress = UIActivityIndicatorView(style: .medium)
    private let folderButton = UIButton(type: .system)
    private let done = UIButton(type: .system)
    private let bookmarkKey = "inboxFolder"
    private var job: Task<Void, Never>?
    private var providers: [NSItemProvider] {
        (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        status.font = .preferredFont(forTextStyle: .body)
        status.adjustsFontForContentSizeCategory = true
        status.textAlignment = .center
        status.numberOfLines = 0
        done.setTitle(L.t("common.done"), for: .normal)
        done.addTarget(self, action: #selector(finish), for: .touchUpInside)
        done.accessibilityIdentifier = "share.done"
        folderButton.setTitle(L.t("extension.choose"), for: .normal)
        folderButton.addTarget(self, action: #selector(chooseFolder), for: .touchUpInside)
        folderButton.accessibilityIdentifier = "share.folder"
        progress.hidesWhenStopped = true
        let stack = UIStackView(arrangedSubviews: [progress, status, folderButton, done])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            folderButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            done.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        if providers.count > 100 || providers.isEmpty {
            status.text = L.t("extension.limit")
            folderButton.isHidden = true
        } else if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI],
                                  relativeTo: nil, bookmarkDataIsStale: &stale) {
                send(to: url)
            } else { explainFolder() }
        } else { explainFolder() }
    }

    @objc private func chooseFolder() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let folder = urls.first { send(to: folder) }
    }

    @objc private func finish() {
        job?.cancel()
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func explainFolder(_ key: String = "extension.setup") {
        status.text = L.t(key)
        folderButton.isHidden = false
    }

    private func send(to folder: URL) {
        folderButton.isHidden = true
        progress.startAnimating()
        status.text = L.t("extension.importing")
        let attachments = providers
        job = Task {
            defer { progress.stopAnimating() }
            let granted = folder.startAccessingSecurityScopedResource()
            defer { if granted { folder.stopAccessingSecurityScopedResource() } }
            guard ShareInbox.isInbox(folder) else {
                UserDefaults.standard.removeObject(forKey: bookmarkKey)
                explainFolder("extension.wrongFolder")
                return
            }
            do {
                let failed = try await Self.stage(attachments, in: folder)
                if let bookmark = try? folder.bookmarkData(options: .minimalBookmark,
                                                          includingResourceValuesForKeys: nil, relativeTo: nil) {
                    UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
                }
                status.text = failed == 0 ? L.t("extension.ready") : L.f("extension.partial", failed)
            } catch {
                if !Task.isCancelled { explainFolder("extension.failed") }
            }
            UIAccessibility.post(notification: .layoutChanged, argument: status)
        }
    }

    private nonisolated static func stage(_ providers: [NSItemProvider], in inbox: URL) async throws -> Int {
        let files = FileManager.default
        let id = UUID().uuidString
        let directory = inbox.appendingPathComponent("." + id, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }

        var manifest: [InboxEntry] = []
        for (index, provider) in providers.enumerated() {
            try Task.checkCancellation()
            let slot = directory.appendingPathComponent(String(index), isDirectory: true)
            let name = provider.suggestedName ?? L.f("image.number", index + 1)
            do {
                let file = try await save(provider, into: slot)
                let live = provider.hasItemConformingToTypeIdentifier(UTType.livePhoto.identifier)
                manifest.append(InboxEntry(name: file.lastPathComponent, path: "\(index)/\(file.lastPathComponent)",
                                           live: live))
            } catch {
                try? files.removeItem(at: slot)
                manifest.append(InboxEntry(name: name, issue: .from(error, fallback: .unavailable)))
            }
        }
        try Task.checkCancellation()
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: directory.appendingPathComponent(ShareInbox.manifest), options: .atomic)
        var finalError: Error?
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: inbox, options: [], error: &coordinatorError) { coordinated in
            do { try files.moveItem(at: directory, to: coordinated.appendingPathComponent(id, isDirectory: true)) }
            catch { finalError = error }
        }
        if let error = finalError ?? coordinatorError { throw error }
        return manifest.filter { $0.issue != nil }.count
    }

    private nonisolated static func save(_ provider: NSItemProvider, into slot: URL) async throws -> URL {
        if let type = provider.registeredTypeIdentifiers.compactMap({ UTType($0) }).first(where: { $0.conforms(to: .image) }) {
            do {
                return try await withCheckedThrowingContinuation { continuation in
                    _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                        continuation.resume(with: Result {
                            guard let url else { throw error ?? ConversionIssue.unavailable }
                            return try localImage(url, into: slot, name: provider.suggestedName)
                        })
                    }
                }
            } catch {
                guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { throw error }
                try? FileManager.default.removeItem(at: slot)
            }
        }
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
            throw ConversionIssue.unsupported
        }
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                continuation.resume(with: Result {
                    let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    guard let url else { throw error ?? ConversionIssue.unavailable }
                    return try localImage(url, into: slot, name: provider.suggestedName)
                })
            }
        }
    }

    private nonisolated static func localImage(_ url: URL, into slot: URL, name: String?) throws -> URL {
        let target = try LocalFiles.copy(url, to: slot, name: name)
        try autoreleasepool { _ = try ImageConverter.inspect(target) }
        return target
    }
}
