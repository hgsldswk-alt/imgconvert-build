import SwiftUI

@MainActor
struct ResultView: View {
    @ObservedObject var model: AppModel
    let batch: ConversionBatch
    let home: () -> Void
    @State private var export: ExportRoute?
    @State private var savingPhotos = false
    @State private var showDelete = false
    @State private var cardFile: URL?
    @Environment(\.dynamicTypeSize) private var dynamicSize

    private var pdf: Bool { batch.options.format == .pdf }
    private var files: [URL] { model.urls(batch) }

    var body: some View {
        Page {
            HStack(spacing: 10) {
                IconControl(label: L.t("result.home"), symbol: "chevron.left", id: "result.home", action: home)
                    .disabled(savingPhotos)
                Text(L.t("result.title")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("result.title")
            }
            Card { summary }
            if let message = model.message {
                Text(message).font(.subheadline).foregroundStyle(Palette.deep)
                    .accessibilityIdentifier("result.message")
            }
            if pdf && files.isEmpty && !batch.successes.isEmpty {
                Card { pdfActions }
            }
            if !batch.successes.isEmpty {
                SectionHeading(title: L.t("result.details"))
                Card {
                    VStack(spacing: 0) {
                        ForEach(batch.successes) { item in row(item) }
                    }
                }
            }
            if batch.failureCount + batch.cancelledCount > 0 {
                SectionHeading(title: L.f("result.incomplete", batch.failureCount + batch.cancelledCount))
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(batch.items.filter { !$0.succeeded }) { item in row(item) }
                        if model.canRetry(batch) {
                            Button { model.retry(batch) } label: {
                                ActionLabel(title: L.t("result.retry"), symbol: "arrow.clockwise")
                            }
                            .accessibilityIdentifier("result.retry")
                        }
                    }
                }
            }
            Button(action: shareSettings) {
                ActionLabel(title: L.t("result.shareSettings"), symbol: "square.and.arrow.up")
            }
            .accessibilityIdentifier("result.shareSettings")
            if model.recents.contains(where: { $0.id == batch.id }) {
                Button { showDelete = true } label: {
                    ActionLabel(title: L.t("result.delete"), symbol: "trash")
                }
                .accessibilityIdentifier("result.delete")
            }
            Label(L.t("result.copies"), systemImage: "checkmark.shield")
                .font(.caption).foregroundStyle(Palette.muted).frame(maxWidth: .infinity)
        }
        .sheet(item: $export, onDismiss: cleanCard) { route in
            ExportController(route: route) { success in
                export = nil
                if success && route.recordExport { model.exported(batch) }
            }
        }
        .sheet(isPresented: $showDelete) {
            ConfirmationScreen(title: L.t("result.delete"), detail: L.t("settings.clear.detail"),
                               accept: L.t("common.delete"), id: "result.delete.confirm") {
                showDelete = false
                model.remove(batch)
            } cancel: { showDelete = false }
            .presentationDetents([.medium, .large])
        }
    }

    private var summary: some View {
        let originals = batch.successes.reduce(Int64(0)) { $0 + ($1.inputBytes ?? 0) }
        let converted = batch.successes.reduce(Int64(0)) { $0 + ($1.outputBytes ?? 0) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                IconBadge(symbol: files.isEmpty ? "exclamationmark" : "checkmark",
                          tint: files.isEmpty ? Palette.orange : Palette.mint, size: 42)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L.f(pdf ? "result.pages" : "result.count", batch.successes.count))
                        .font(.title3.bold()).accessibilityIdentifier("result.count")
                    if pdf && !files.isEmpty {
                        Text(L.f("result.pdf.file", batch.pdfPath ?? "", L.bytes(batch.pdfBytes))).font(.caption)
                    }
                    Text(L.f("result.failCancel", batch.failureCount, batch.cancelledCount))
                        .font(.caption).foregroundStyle(Palette.muted)
                    Label(L.t(batch.options.stripLocation ? "result.stripped" : "note.maybeLocation"),
                          systemImage: "location.slash")
                        .font(.caption).foregroundStyle(Palette.muted)
                }
            }
            if !batch.successes.isEmpty {
                let layout = dynamicSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                              : AnyLayout(HStackLayout(alignment: .center))
                layout {
                    sizeBox(L.t("result.before"), L.bytes(originals))
                    if !dynamicSize.isAccessibilitySize {
                        Image(systemName: "arrow.right").foregroundStyle(Palette.muted).accessibilityHidden(true)
                    }
                    sizeBox(L.f("result.after", batch.options.format.rawValue),
                            pdf ? L.bytes(batch.pdfBytes) : L.bytes(converted))
                }
                .padding(.vertical, 8)
            }
            if !files.isEmpty {
                if batch.options.format.savesToPhotos {
                    Button(action: savePhotos) {
                        ActionLabel(title: L.t(savingPhotos ? "export.saving" : "export.photos"),
                                    symbol: "square.and.arrow.down", primary: true)
                    }
                    .accessibilityIdentifier("export.photos")
                    .disabled(savingPhotos)
                }
                let layout = (pdf || dynamicSize.isAccessibilitySize) ? AnyLayout(VStackLayout(spacing: 8))
                                                                      : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Button { export = .files(files) } label: {
                        ActionLabel(title: L.t("export.files"), symbol: "folder", primary: pdf)
                    }
                    .accessibilityIdentifier("export.files")
                    Button { export = .share(files.map { $0 as Any }, recordExport: true) } label: {
                        ActionLabel(title: L.t("export.share"), symbol: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("export.share")
                }
                .disabled(savingPhotos)
            }
        }
    }

    private var pdfActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let issue = batch.pdfIssue {
                Text(L.t("error.\(issue.rawValue)")).font(.subheadline)
            }
            if batch.failureCount + batch.cancelledCount > 0 {
                Text(L.f("result.skip.description", batch.failureCount + batch.cancelledCount)).font(.subheadline)
            }
            Button { model.confirmPDF(batch) } label: {
                ActionLabel(title: L.t(batch.failureCount + batch.cancelledCount > 0 ? "result.skip" : "result.buildPDF"),
                            symbol: "doc.badge.plus", primary: true)
            }
            .accessibilityIdentifier("result.confirmPDF")
        }
    }

    private func sizeBox(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(Palette.muted)
            Text(value).font(.system(.title3, design: .rounded, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ item: ConvertedItem) -> some View {
        let format = OutputFormat(rawValue: item.inputFormat ?? "") ?? batch.options.format
        let detail: String
        if let issue = item.issue {
            detail = [item.inputFormat, item.inputBytes.map { L.bytes($0) }, L.t("error.\(issue.rawValue)")]
                .compactMap { $0 }.joined(separator: " · ")
        } else {
            let converted = L.f("result.row", item.inputFormat ?? "—", L.bytes(item.inputBytes),
                                pdf ? "JPEG" : batch.options.format.rawValue, L.bytes(item.outputBytes))
            let notes = item.notes.map { note -> String in
                if note == .composited { return L.f("note.composited", String(format: "#%06X", batch.options.background)) }
                return L.t("note.\(note.rawValue)")
            }
            let dimensions = item.width.flatMap { width in item.height.map { "\(width) × \($0) px" } }
            detail = ([converted] + [dimensions].compactMap { $0 } + notes).joined(separator: " · ")
        }
        return IconRow(title: pdf ? item.name : (item.path ?? item.name),
                       detail: detail, symbol: item.succeeded ? format.symbol : "exclamationmark.circle",
                       tint: item.succeeded ? format.tint : Palette.orange) {
            StatusPill(title: L.t(item.succeeded ? "status.done" : (item.issue == .cancelled ? "status.cancelled" : "status.failed")),
                       good: item.succeeded)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("result.row.\(item.order)")
    }

    private func savePhotos() {
        savingPhotos = true
        Task {
            defer { savingPhotos = false }
            do {
                try await PhotoExport.write(files)
                model.exported(batch)
            } catch {
                let issue = error as? PhotoExport.Error
                model.message = L.t(issue == .permission ? "export.permission" : "export.failed")
            }
        }
    }

    private func shareSettings() {
        let content = Sharing.content(format: batch.options.format, code: batch.options.code, milestone: nil)
        cardFile = content.file
        export = .share(content.items, recordExport: false)
    }

    private func cleanCard() {
        if let cardFile { try? FileManager.default.removeItem(at: cardFile) }
        cardFile = nil
    }
}
