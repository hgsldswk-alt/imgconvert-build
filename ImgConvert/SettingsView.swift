import SwiftUI
import UIKit

@MainActor
struct SettingsView: View {
    @ObservedObject var model: AppModel
    let close: () -> Void
    @State private var importing = false
    @State private var clearing = false
    @State private var export: ExportRoute?
    @State private var cardFile: URL?
    @State private var didCopy = false
    @State private var edge = "original"
    @State private var pixels = ""

    var body: some View {
        Page {
            HStack {
                Text(L.t("settings.title")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                IconControl(label: L.t("common.done"), symbol: "xmark", id: "settings.done", action: close)
            }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading(title: L.t("settings.privacy"))
                    Toggle(L.t("settings.strip"), isOn: $model.options.stripLocation)
                        .tint(Palette.blue)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("settings.strip")
                    Text(L.t("settings.privacy.detail")).font(.caption).foregroundStyle(Palette.muted)
                }
            }
            Card { imageOptions }
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeading(title: L.t("settings.code"))
                    Text(model.options.code).font(.system(.body, design: .monospaced))
                    Button {
                        UIPasteboard.general.string = model.options.code
                        didCopy = true
                    } label: {
                        ActionLabel(title: L.t(didCopy ? "settings.copied" : "settings.copy"), symbol: "doc.on.doc")
                    }
                    .accessibilityIdentifier("settings.copy")
                    Button { importing = true } label: {
                        ActionLabel(title: L.t("settings.import"), symbol: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("settings.import")
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeading(title: L.t("settings.milestones"))
                    Text(L.f("settings.total", model.engagement.total)).font(.subheadline)
                    ForEach(model.engagement.visibleMilestones, id: \.self) { value in
                        IconRow(title: L.f("milestone.title", value), detail: L.t("milestone.detail"),
                                symbol: "rosette", tint: Palette.orange) {
                            IconControl(label: L.t("milestone.dismiss"), symbol: "xmark",
                                        id: "milestone.dismiss.\(value)") { model.dismissMilestone(value) }
                        }
                        Button { share(value) } label: {
                            ActionLabel(title: L.t("milestone.share"), symbol: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("milestone.share.\(value)")
                    }
                    Button { share(nil) } label: {
                        ActionLabel(title: L.t("settings.share"), symbol: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("settings.share")
                }
            }
            if !model.recents.isEmpty {
                Button { clearing = true } label: {
                    ActionLabel(title: L.t("settings.clear"), symbol: "trash")
                }
                .accessibilityIdentifier("settings.clear")
            }
            if let message = model.message {
                Text(message).font(.subheadline).foregroundStyle(Palette.deep)
            }
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            let feedbackAddress: URLComponents? = {
                var components = URLComponents(string: "mailto:2522855586@qq.com")
                components?.queryItems = [URLQueryItem(name: "subject", value: "Image Converter \(version) Feedback")]
                return components
            }()
            if let feedbackAddress, let feedbackURL = feedbackAddress.url {
                let email = feedbackAddress.path
                Link(destination: feedbackURL) {
                    Card {
                        IconRow(title: L.t("settings.feedback"), detail: email,
                                symbol: "envelope", tint: Palette.blue) { EmptyView() }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.feedback")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !model.inputs.isEmpty {
                Button {
                    close()
                    model.convert()
                } label: {
                    ActionLabel(title: L.f("home.convert", model.inputs.count),
                                symbol: "arrow.triangle.2.circlepath", primary: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.convert")
                .frame(maxWidth: 520)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(Palette.paper)
            }
        }
        .onAppear {
            if let length = model.options.longestEdge {
                edge = [1080, 2048, 4096].contains(length) ? String(length) : "custom"
                pixels = String(length)
            }
        }
        .sheet(isPresented: $importing) {
            PresetImport(apply: { preset in
                model.options.apply(preset)
                didCopy = false
                importing = false
                close()
            }, close: { importing = false })
        }
        .sheet(isPresented: $clearing) {
            ConfirmationScreen(title: L.t("settings.clear"), detail: L.t("settings.clear.detail"),
                               accept: L.t("common.delete"), id: "settings.clear.confirm") {
                model.clearHistory()
                clearing = false
            } cancel: { clearing = false }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $export, onDismiss: {
            if let cardFile { try? FileManager.default.removeItem(at: cardFile) }
            cardFile = nil
        }) { route in
            ExportController(route: route) { _ in export = nil }
        }
    }

    private var imageOptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: L.t("settings.image"))
            Picker(L.t("settings.edge"), selection: $edge) {
                Text(L.t("settings.originalSize")).tag("original")
                ForEach([1080, 2048, 4096], id: \.self) { value in
                    Text("\(value) px").tag(String(value))
                }
                Text(L.t("settings.custom")).tag("custom")
            }
            .pickerStyle(.menu).frame(minHeight: 44)
            .accessibilityIdentifier("settings.edge")
            .onChange(of: edge) { _, value in
                if value != "custom" { model.options.longestEdge = Int(value) }
                else if let size = validPixels { model.options.longestEdge = size }
            }
            if edge == "custom" {
                TextField(L.t("settings.edge.range"), text: $pixels).keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder).frame(minHeight: 44)
                    .accessibilityIdentifier("settings.edge.custom")
                    .onChange(of: pixels) { _, _ in
                        if let size = validPixels { model.options.longestEdge = size }
                    }
                if validPixels == nil { Text(L.t("settings.edge.range")).font(.caption).foregroundStyle(Palette.muted) }
            }
            Divider()
            Text(L.t("settings.background")).font(.subheadline.weight(.semibold))
            HStack(spacing: 10) {
                swatch("white", 0xFFFFFF)
                swatch("gray", 0xE5E7EB)
                swatch("black", 0x000000)
                Spacer()
                ColorPicker(L.t("settings.customColor"), selection: selectedColor, supportsOpacity: false)
                    .labelsHidden().frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("settings.color.custom")
            }
            Text(L.t("settings.background.detail")).font(.caption).foregroundStyle(Palette.muted)
            Divider()
            Picker(L.t("settings.naming"), selection: $model.options.naming) {
                ForEach(FileNaming.allCases) { mode in
                    Text(L.t("naming.\(mode.rawValue)")).tag(mode)
                }
            }
            .pickerStyle(.menu).frame(minHeight: 44)
            .accessibilityIdentifier("settings.naming")
            if model.options.naming == .prefix {
                TextField(L.t("settings.prefix"), text: $model.options.prefix)
                    .textFieldStyle(.roundedBorder).frame(minHeight: 44)
                    .accessibilityIdentifier("settings.prefix")
            }
        }
        .tint(Palette.deep)
    }

    private var validPixels: Int? {
        guard let size = Int(pixels), (320...8192).contains(size) else { return nil }
        return size
    }

    private var selectedColor: Binding<Color> {
        Binding(get: { Color(rgb: model.options.background) }, set: { color in
            var red: CGFloat = 0
            var green: CGFloat = 0
            var blue: CGFloat = 0
            if UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: nil) {
                func byte(_ channel: CGFloat) -> UInt32 { UInt32((min(1, max(0, channel)) * 255).rounded()) }
                model.options.background = (byte(red) << 16) | (byte(green) << 8) | byte(blue)
            }
        })
    }

    private func swatch(_ name: String, _ rgb: UInt32) -> some View {
        let active = model.options.background == rgb
        return Button { model.options.background = rgb } label: {
            Circle().fill(Color(rgb: rgb))
                .overlay { Circle().strokeBorder(active ? Palette.blue : Palette.line, lineWidth: active ? 3 : 1) }
                .overlay {
                    if active {
                        Image(systemName: "checkmark").font(.subheadline.bold())
                            .foregroundStyle(name == "black" ? .white : Palette.deep)
                    }
                }
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(L.t("color.\(name)"))
        .accessibilityIdentifier("settings.color.\(name)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func share(_ milestone: Int?) {
        let content = Sharing.content(format: model.options.format, code: model.options.code, milestone: milestone)
        cardFile = content.file
        export = .share(content.items, recordExport: false)
    }
}

struct PresetImport: View {
    let apply: (FormatPreset) -> Void
    let close: () -> Void
    @State private var code = ""
    @State private var preview: FormatPreset?
    @State private var invalid = false
    @FocusState private var typing: Bool

    var body: some View {
        Page {
            HStack {
                Text(L.t("settings.import")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                IconControl(label: L.t("common.done"), symbol: "xmark", id: "preset.close", action: close)
            }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("IMGC1:JPG:90", text: $code)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder).frame(minHeight: 44).focused($typing)
                        .accessibilityLabel(L.t("preset.field")).accessibilityIdentifier("preset.code")
                        .onChange(of: code) { _, value in
                            let normalized = String(value.prefix(32))
                            if normalized != value { code = normalized }
                            preview = FormatPreset(code: normalized)
                            invalid = preview == nil && normalized.count >= 11
                        }
                    PasteButton(payloadType: String.self) { values in
                        if let value = values.first { code = value }
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("preset.paste")
                    if invalid {
                        Text(L.t("preset.invalid")).foregroundStyle(Palette.ink)
                            .accessibilityIdentifier("preset.invalid")
                    }
                    if let preview {
                        Text(L.f("preset.detail", preview.format.rawValue, preview.quality))
                            .font(.headline).accessibilityIdentifier("preset.detail")
                        if preview.format == .png {
                            Text(L.t("home.lossless")).font(.caption).foregroundStyle(Palette.muted)
                        }
                        Button {
                            typing = false
                            apply(preview)
                        } label: {
                            ActionLabel(title: L.t("preset.apply"), symbol: "checkmark", primary: true)
                        }
                        .accessibilityIdentifier("preset.apply")
                    }
                }
            }
        }
    }

}

struct ConfirmationScreen: View {
    let title: String
    let detail: String
    let accept: String
    let id: String
    let approve: () -> Void
    let cancel: () -> Void

    var body: some View {
        Page {
            Text(title).font(.title2.bold())
            Text(detail).font(.body)
            Button(action: approve) { ActionLabel(title: accept, symbol: "trash", primary: true) }
                .accessibilityIdentifier(id)
            Button(action: cancel) { ActionLabel(title: L.t("common.cancel"), symbol: "xmark") }
                .accessibilityIdentifier(id + ".cancel")
        }
    }
}
