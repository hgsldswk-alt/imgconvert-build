import PhotosUI
import SwiftUI

@MainActor
struct HomeView: View {
    @ObservedObject var model: AppModel
    let settings: () -> Void
    let files: () -> Void
    let testPhotos: (() -> Void)?
    @State private var photos: [PhotosPickerItem] = []
    @State private var showingOrder = false
    @Environment(\.dynamicTypeSize) private var dynamicSize
    @ScaledMetric(relativeTo: .title2) private var heroHeight = 116.0

    var body: some View {
        Page {
            HStack {
                Text(L.t("app.title")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                IconControl(label: L.t("settings.title"), symbol: "slider.horizontal.3", id: "home.settings", action: settings)
            }
            Card(padding: 10) {
                VStack(spacing: 8) {
                    hero
                    if model.inputs.isEmpty {
                        photoButton(title: L.t("home.photos"), primary: true, id: "home.photos")
                        filesButton
                    } else {
                        Button(action: model.convert) {
                            ActionLabel(title: L.f("home.convert", model.inputs.count), symbol: "arrow.triangle.2.circlepath", primary: true)
                        }
                        .accessibilityIdentifier("home.convert")
                        if model.showingSharedInput {
                            let failed = model.inputs.filter { $0.importIssue != nil }.count
                            Text(L.f("home.received", model.inputs.count - failed))
                                .font(.subheadline).foregroundStyle(Palette.muted)
                                .accessibilityIdentifier("home.shared")
                            if failed > 0 {
                                Text(L.f("home.importFailed", failed)).font(.caption).foregroundStyle(Palette.ink)
                            }
                        }
                        if model.showingSharedInput || (model.options.format == .pdf && model.inputs.count > 1) {
                            Button { showingOrder = true } label: {
                                ActionLabel(title: L.t(model.options.format == .pdf ? "home.order" : "home.importReview"),
                                            symbol: model.options.format == .pdf ? "arrow.up.arrow.down" : "list.bullet")
                            }
                            .accessibilityIdentifier("home.order")
                        }
                        let layout = dynamicSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
                        layout {
                            photoButton(title: L.t("home.change"), primary: false, id: "home.photos")
                            filesButton
                        }
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 11) {
                    SectionHeading(title: L.t("home.format"))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                                count: dynamicSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                        ForEach(OutputFormat.allCases) { format in formatTile(format) }
                    }
                    if model.options.format.usesQuality {
                        Divider()
                        HStack {
                            Text(L.t("home.quality")).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(L.f("home.percent", model.options.quality)).monospacedDigit().fontWeight(.semibold)
                        }
                        Slider(value: Binding(get: { Double(model.options.quality) },
                                              set: { model.options.quality = Int($0) }), in: 50...100, step: 1)
                            .tint(Palette.blue)
                            .accessibilityLabel(L.t("home.quality"))
                            .accessibilityValue(L.f("home.percent", model.options.quality))
                            .accessibilityIdentifier("home.quality")
                    } else {
                        Text(L.t(model.options.format == .png ? "home.lossless" : "home.lossless.other")).font(.caption).foregroundStyle(Palette.muted)
                    }
                }
            }
            SectionHeading(title: L.t("home.recent"))
            Card {
                if model.recents.isEmpty {
                    VStack(spacing: 9) {
                        Image("EmptyArt").resizable().scaledToFit().frame(height: 96)
                            .accessibilityHidden(true)
                        Text(L.t("home.empty")).font(.subheadline).foregroundStyle(Palette.muted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                    .accessibilityIdentifier("home.empty")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(model.recents.enumerated()), id: \.element.id) { index, batch in
                            if index > 0 { Divider() }
                            Button { model.open(batch) } label: {
                                IconRow(title: batch.successes.first?.name ?? batch.options.format.rawValue,
                                        detail: L.f("home.recent.detail", batch.successes.count, batch.options.format.rawValue,
                                                    batch.date.formatted(date: .abbreviated, time: .omitted)),
                                        symbol: batch.options.format.symbol, tint: batch.options.format.tint) {
                                    StatusPill(title: L.t(batch.failureCount + batch.cancelledCount > 0 ? "status.partial" : "status.done"),
                                               good: batch.failureCount + batch.cancelledCount == 0)
                                    Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
                                }
                            }
                            .accessibilityIdentifier("home.recent.\(index)")
                        }
                    }
                }
            }
            Label(L.t("home.local"), systemImage: "checkmark.shield")
                .font(.caption).foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity)
            if let message = model.message {
                Text(message).font(.subheadline).foregroundStyle(Palette.muted)
            }
        }
        .sheet(isPresented: $showingOrder) { SelectionOrder(model: model) { showingOrder = false } }
        .onChange(of: photos) { _, chosen in
            model.select(photos: chosen)
            if !chosen.isEmpty { photos = [] }
        }
    }

    private var hero: some View {
        Group {
            if dynamicSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    heroText
                    Image("HeroArt").resizable().scaledToFit().frame(height: 105)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                .padding(12)
            } else {
                GeometryReader { geometry in
                    HStack(spacing: 5) {
                        heroText.frame(maxWidth: .infinity, alignment: .leading)
                        Image("HeroArt")
                            .resizable().scaledToFit()
                            .frame(width: geometry.size.width * 0.45, height: geometry.size.height - 10)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity)
                }
                .frame(height: heroHeight)
            }
        }
        .background(LinearGradient(colors: [Color(rgb: 0xF4F9FF), Color(rgb: 0xE8F3FF)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 13))
    }

    private var heroText: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L.t("home.hero")).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
            Text(L.t("home.limit")).font(.caption).foregroundStyle(Palette.muted)
        }
    }

    @ViewBuilder private func photoButton(title: String, primary: Bool, id: String) -> some View {
        if let testPhotos {
            Button(action: testPhotos) { ActionLabel(title: title, symbol: "photo.on.rectangle", primary: primary) }
                .accessibilityIdentifier(id)
        } else {
            PhotosPicker(selection: $photos, maxSelectionCount: 100, selectionBehavior: .ordered,
                         matching: .any(of: [.images, .livePhotos]), preferredItemEncoding: .current) {
                ActionLabel(title: title, symbol: "photo.on.rectangle", primary: primary)
            }
            .accessibilityIdentifier(id)
        }
    }

    private var filesButton: some View {
        Button(action: files) { ActionLabel(title: L.t("home.files"), symbol: "folder") }
            .accessibilityIdentifier("home.files")
    }

    private func formatTile(_ format: OutputFormat) -> some View {
        let selected = model.options.format == format
        return Button { model.options.format = format } label: {
            HStack(spacing: 7) {
                IconBadge(symbol: format.symbol, tint: format.tint, size: 34)
                Text(format.rawValue).font(.subheadline.bold())
                Spacer(minLength: 2)
                if selected {
                    Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Palette.deep)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 48)
            .background(selected ? Palette.blue.opacity(0.08) : Color.white, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Palette.blue : Palette.line) }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("format.\(format.rawValue)")
    }
}
