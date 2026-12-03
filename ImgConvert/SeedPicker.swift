#if DEBUG
import ImageIO
import SwiftUI

@MainActor
struct SeedPicker: View {
    @ObservedObject var model: AppModel
    let close: () -> Void
    @State private var selection: Set<Int> = [0, 1, 2]
    private let names = ["Coast-01.heic", "Coast-02.heic", "Coast-03.png"]
    private var failure: Bool { ProcessInfo.processInfo.arguments.contains("-seed-failure") }

    var body: some View {
        Page {
            HStack {
                Text(L.t("home.photos")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                IconControl(label: L.t("common.done"), symbol: "xmark", id: "seed.close", action: close)
            }
            Card {
                ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                    Button {
                        if selection.contains(index) { selection.remove(index) }
                        else { selection.insert(index) }
                    } label: {
                        IconRow(title: name, detail: index == 2 ? "PNG" : "HEIC",
                                symbol: "photo", tint: index == 2 ? Palette.mint : Palette.blue) {
                            if selection.contains(index) { Image(systemName: "checkmark") }
                        }
                    }
                    .accessibilityIdentifier("seed.photo.\(index)")
                    .accessibilityAddTraits(selection.contains(index) ? .isSelected : [])
                }
            }
            Button(action: finish) { ActionLabel(title: L.t("common.done"), symbol: "checkmark", primary: true) }
                .accessibilityIdentifier("seed.done")
                .disabled(selection.isEmpty)
        }
    }

    private func finish() {
        var inputs: [ConversionInput] = selection.sorted().compactMap { index in
            guard let url = try? SeedImages.make(name: names[index], index: index) else { return nil }
            return ConversionInput(name: names[index], origin: .staged(url, live: index == 1))
        }
        if ProcessInfo.processInfo.arguments.contains("-shot-progress"), !inputs.isEmpty {
            let templates = inputs
            for index in templates.count..<100 {
                var item = templates[index % templates.count]
                item.id = UUID()
                inputs.append(item)
            }
        }
        if failure, let url = try? SeedImages.make(name: "Retry.png", index: 2) {
            inputs.append(ConversionInput(name: url.lastPathComponent, origin: .retryFixture(url)))
        }
        if !inputs.isEmpty { model.select(inputs) }
        else { model.message = L.t("error.encoding") }
        close()
    }
}

enum SeedImages {
    static func make(name: String, index: Int) throws -> URL {
        let location = FileManager.default.temporaryDirectory.appendingPathComponent("ImgConvertFixtures")
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
        let url = location.appendingPathComponent(name)
        let transparent = url.pathExtension == "png"
        let format = transparent ? OutputFormat.png : .heic
        let width = [800, 620, 960][index]
        let height = [520, 820, 650][index]
        let color = CGColorSpace(name: CGColorSpace.sRGB)!
        let alpha = transparent ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: color, bitmapInfo: alpha.rawValue),
              let writer = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil)
        else { throw ConversionIssue.encoding }
        if !transparent {
            context.setFillColor(red: 0.24, green: 0.53, blue: 0.88, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.setFillColor(red: 0.38, green: 0.85, blue: 0.69, alpha: transparent ? 0.58 : 1)
        context.fillEllipse(in: CGRect(x: 55, y: 40, width: width - 120, height: height - 80))
        context.setFillColor(red: 1, green: 0.68, blue: 0.31, alpha: 1)
        context.fillEllipse(in: CGRect(x: 190, y: 200, width: 100, height: 100))
        guard let image = context.makeImage() else { throw ConversionIssue.encoding }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw ConversionIssue.encoding }
        return url
    }
}
#endif
