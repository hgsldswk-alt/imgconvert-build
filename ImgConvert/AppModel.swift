import PhotosUI
import StoreKit
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var options = ConversionOptions() {
        didSet {
            var stored = options
            stored.format = .jpg
            stored.quality = 90
            if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: "options") }
        }
    }
    @Published var inputs: [ConversionInput] = []
    @Published var recents: [ConversionBatch] = []
    @Published var outcome: ConversionBatch?
    @Published private(set) var progress: WorkProgress?
    @Published private(set) var cancelling = false
    @Published var message: String?
    @Published private(set) var engagement = Engagement()
    @Published var showingSharedInput = false

    private let store: BatchStore
    private let defaults: UserDefaults
    private var worker: Task<ConversionBatch, Never>?
    private var runID: UUID?
    private var session: (batch: UUID, inputs: [ConversionInput], inbox: URL?)?
    private var selectedInbox: URL?
    private var inbox: URL?

    init() {
        #if DEBUG
        let testing = ProcessInfo.processInfo.arguments.contains("-ui-testing")
        let reset = testing && ProcessInfo.processInfo.arguments.contains("-reset")
        #else
        let testing = false
        let reset = false
        #endif
        store = BatchStore(testing: testing)
        defaults = testing ? UserDefaults(suiteName: "ImgConvertUITests")! : .standard
        if reset { defaults.removePersistentDomain(forName: "ImgConvertUITests") }
        if let data = defaults.data(forKey: "options"),
           let saved = try? JSONDecoder().decode(ConversionOptions.self, from: data) { options = saved }
        if let data = defaults.data(forKey: "engagement"),
           let saved = try? JSONDecoder().decode(Engagement.self, from: data) { engagement = saved }
        do {
            try store.prepare(reset: reset)
            if !testing { inbox = try store.inbox() }
            recents = store.archive()
        } catch {
            message = L.t("error.space")
        }
    }

    func receiveSharedImages() {
        guard let inbox, inputs.isEmpty, outcome == nil, progress == nil else { return }
        do {
            if let (location, batch) = try store.claim(from: inbox) {
                selectedInbox = location
                inputs = batch
                showingSharedInput = true
            }
        } catch { message = L.t("error.unavailable") }
    }

    func select(_ newInputs: [ConversionInput]) {
        if let selectedInbox { try? FileManager.default.removeItem(at: selectedInbox) }
        selectedInbox = nil
        showingSharedInput = false
        inputs = Array(newInputs.prefix(100))
    }

    func select(photos: [PhotosPickerItem]) {
        guard !photos.isEmpty else { return }
        select(photos.enumerated().map { index, photo in
            ConversionInput(name: L.f("image.number", index + 1), origin: .photo(photo))
        })
    }

    func select(files urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count > 100 { message = L.t("selection.limit") }
        select(urls.prefix(100).map { url in
            let scope = url.startAccessingSecurityScopedResource()
            defer { if scope { url.stopAccessingSecurityScopedResource() } }
            let bookmark = try? url.bookmarkData(options: .minimalBookmark,
                                                 includingResourceValuesForKeys: nil, relativeTo: nil)
            return ConversionInput(name: url.lastPathComponent, origin: .file(url, bookmark))
        })
    }

    func convert() {
        guard !inputs.isEmpty, worker == nil else { return }
        if let session {
            if let inbox = session.inbox { try? FileManager.default.removeItem(at: inbox) }
            if !recents.contains(where: { $0.id == session.batch }) { try? store.delete(session.batch) }
        }
        let id = UUID()
        let items = inputs.enumerated().map { index, input in
            ConvertedItem(id: input.id, order: index, name: input.name)
        }
        let batch = ConversionBatch(id: id, date: .now, options: options, items: items)
        session = (id, inputs, selectedInbox)
        selectedInbox = nil
        inputs = []
        showingSharedInput = false
        options.format = .jpg
        options.quality = 90
        start(batch)
    }

    func canRetry(_ batch: ConversionBatch) -> Bool {
        session?.batch == batch.id && batch.failureCount > 0
    }

    func retry(_ batch: ConversionBatch) {
        guard canRetry(batch), worker == nil else { return }
        start(batch, retry: true)
    }

    func confirmPDF(_ batch: ConversionBatch) {
        guard worker == nil, !batch.successes.isEmpty else { return }
        var confirmed = batch
        confirmed.skippedConfirmed = true
        start(confirmed, pdfOnly: true)
    }

    func cancel() {
        guard worker != nil else { return }
        cancelling = true
        worker?.cancel()
    }

    private func start(_ batch: ConversionBatch, retry: Bool = false, pdfOnly: Bool = false) {
        outcome = nil
        message = nil
        cancelling = false
        let id = UUID()
        runID = id
        let directory = store.folder(batch.id)
        let inputs = session?.inputs ?? []
        progress = WorkProgress(done: 0, total: retry ? batch.failureCount : batch.items.count,
                                current: "", stage: pdfOnly ? .pdf : .reading)

        let report: @Sendable (WorkProgress) async -> Void = { [weak self] update in
            await self?.update(update, id: id)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-shot-progress"), update.stage == .reading {
                try? await Task.sleep(for: .milliseconds(900))
            }
            #endif
        }
        let task = Task.detached(priority: .userInitiated) {
            var result = batch
            if !pdfOnly {
                result = await BatchEngine.process(batch, inputs: inputs, directory: directory,
                                                   retry: retry, progress: report)
                if retry && result.successes.count > batch.successes.count {
                    result.pdfPath = nil
                    result.pdfBytes = nil
                    result.pdfIssue = nil
                    result.skippedConfirmed = false
                }
            }
            if result.options.format == .pdf, result.pdfPath == nil, !result.successes.isEmpty,
               !Task.isCancelled, pdfOnly || (result.failureCount == 0 && result.cancelledCount == 0) {
                do {
                    (result.pdfPath, result.pdfBytes) = try await BatchEngine.writePDF(result, in: directory, progress: report)
                    result.pdfIssue = nil
                } catch { result.pdfIssue = .from(error) }
            }
            return result
        }
        worker = task
        Task { [weak self] in
            let result = await task.value
            self?.complete(result, id: id)
        }
    }

    private func update(_ value: WorkProgress, id: UUID) {
        guard runID == id, !cancelling else { return }
        progress = value
    }

    private func complete(_ batch: ConversionBatch, id: UUID) {
        guard runID == id else { return }
        worker = nil
        runID = nil
        progress = nil
        cancelling = false
        outcome = batch
        if session?.batch == batch.id, let inbox = session?.inbox {
            do { try store.markUsed(inbox) }
            catch { message = L.t("error.history") }
        }
        if !batch.outputPaths.isEmpty {
            if batch.cancelledCount == 0 {
                engagement.converted(batch.id, date: batch.date)
                saveEngagement()
            }
            do { try store.save(batch) }
            catch { message = L.t("error.history") }
        }
        recents = store.archive(preserving: batch.id)
    }

    func urls(_ batch: ConversionBatch) -> [URL] {
        batch.outputPaths.map { store.folder(batch.id).appendingPathComponent($0) }
    }

    func open(_ batch: ConversionBatch) {
        message = nil
        outcome = batch
    }

    func home() {
        outcome = nil
        message = nil
        receiveSharedImages()
    }

    func remove(_ batch: ConversionBatch) {
        do {
            try store.delete(batch.id)
            recents.removeAll { $0.id == batch.id }
            if session?.batch == batch.id {
                if let url = session?.inbox { try? FileManager.default.removeItem(at: url) }
                session = nil
            }
            home()
        } catch { message = L.t("error.history") }
    }

    func clearHistory() {
        for batch in recents {
            do { try store.delete(batch.id) }
            catch { message = L.t("error.history") }
        }
        recents = store.archive(preserving: session?.batch)
        if let session, !recents.contains(where: { $0.id == session.batch }) {
            if let url = session.inbox { try? FileManager.default.removeItem(at: url) }
            self.session = nil
        }
    }

    func exported(_ batch: ConversionBatch) {
        let ratingWasPending = engagement.ratingPending
        engagement.exported(batch: batch.id, items: batch.successes.map(\.id))
        if batch.cancelledCount > 0 { engagement.ratingPending = ratingWasPending }
        saveEngagement()
        message = L.t("export.done")
    }

    func dismissMilestone(_ value: Int) {
        engagement.dismissed.insert(value)
        saveEngagement()
    }

    private func saveEngagement() {
        if let data = try? JSONEncoder().encode(engagement) { defaults.set(data, forKey: "engagement") }
    }

    func shouldRequestRating() -> Bool {
        guard worker == nil, inputs.isEmpty, outcome == nil, message == nil,
              let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              engagement.takeRating(version: version, now: .now) else { return false }
        saveEngagement()
        return true
    }
}
