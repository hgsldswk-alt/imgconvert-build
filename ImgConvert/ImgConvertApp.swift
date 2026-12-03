import StoreKit
import SwiftUI
import UniformTypeIdentifiers

@main
@MainActor
struct ImgConvertApp: App {
    var body: some Scene {
        WindowGroup {
            RootView().preferredColorScheme(.light)
        }
    }
}

@MainActor
struct RootView: View {
    @StateObject private var model = AppModel()
    @State private var showingSettings = false
    @State private var showingFixtures = false
    @State private var lookingForFiles = false
    @State private var ratingTicket: UUID?
    @Environment(\.scenePhase) private var scene
    @Environment(\.requestReview) private var requestReview

    var body: some View {
        Group {
            if showingSettings {
                SettingsView(model: model) { showingSettings = false }
            } else if let progress = model.progress {
                ProgressScreen(progress: progress, cancelling: model.cancelling, cancel: model.cancel)
            } else if let batch = model.outcome {
                ResultView(model: model, batch: batch) {
                    model.home()
                    ratingTicket = UUID()
                }
                .id(batch.id)
            } else {
                HomeView(model: model, settings: { showingSettings = true }, files: { lookingForFiles = true },
                         testPhotos: seedEnabled ? { showingFixtures = true } : nil)
            }
        }
        .fileImporter(isPresented: $lookingForFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) {
            switch $0 {
            case .success(let urls): model.select(files: urls)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { model.message = L.t("error.unavailable") }
            }
        }
        .sheet(isPresented: $showingFixtures) {
            #if DEBUG
            SeedPicker(model: model) { showingFixtures = false }
            #else
            EmptyView()
            #endif
        }
        .onChange(of: scene, initial: true) { _, phase in
            if phase == .active { model.receiveSharedImages() }
        }
        .task(id: ratingTicket) {
            guard !seedEnabled, ratingTicket != nil else { return }
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, scene == .active, !showingSettings, !showingFixtures, !lookingForFiles else { return }
            if model.shouldRequestRating() { requestReview() }
        }
    }

    private var seedEnabled: Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-ui-testing") && args.contains("-seed")
        #else
        return false
        #endif
    }
}

struct ProgressScreen: View {
    let progress: WorkProgress
    let cancelling: Bool
    let cancel: () -> Void

    var body: some View {
        Page {
            Text(L.t("work.title")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    IconBadge(symbol: "arrow.triangle.2.circlepath", tint: Palette.blue, size: 48)
                    Text(L.f("work.count", progress.done, progress.total))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .monospacedDigit().accessibilityIdentifier("work.count")
                    ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                        .tint(Palette.blue)
                    Text(L.t(stageKey)).font(.headline)
                    if !progress.current.isEmpty {
                        Text(progress.current).font(.subheadline).foregroundStyle(Palette.muted)
                    }
                    Button(action: cancel) {
                        ActionLabel(title: L.t(cancelling ? "work.stopping" : "work.cancel"), symbol: "xmark")
                    }
                    .accessibilityIdentifier("work.cancel")
                    .disabled(cancelling)
                }
            }
        }
    }

    private var stageKey: String {
        if cancelling { return "work.stopping" }
        switch progress.stage {
        case .reading: return "work.reading"
        case .encoding: return "work.encoding"
        case .pdf: return "work.pdf"
        }
    }
}
