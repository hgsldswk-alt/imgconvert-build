import CoreImage
import CoreImage.CIFilterBuiltins
import Photos
import SwiftUI
import UIKit

enum PhotoExport {
    enum Error: Swift.Error, Equatable { case permission, failed }

    static func write(_ urls: [URL]) async throws {
        guard !urls.isEmpty else { throw Error.failed }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Error.permission }
        try await PHPhotoLibrary.shared().performChanges {
            for url in urls {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: url, options: nil)
            }
        }
    }
}

enum ExportRoute: Identifiable {
    case files([URL])
    case share([Any], recordExport: Bool)

    var id: String {
        switch self {
        case .files: return "files"
        case .share: return "share"
        }
    }

    var recordExport: Bool {
        switch self {
        case .files: return true
        case .share(_, let record): return record
        }
    }
}

struct ExportController: UIViewControllerRepresentable {
    let route: ExportRoute
    var completion: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion) }

    func makeUIViewController(context: Context) -> UIViewController {
        switch route {
        case .files(let urls):
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-ui-testing") {
                let done = context.coordinator.finish
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    for url in urls {
                        let target = URL.documentsDirectory.appendingPathComponent(url.lastPathComponent)
                        try? FileManager.default.removeItem(at: target)
                        try? FileManager.default.copyItem(at: url, to: target)
                    }
                    done(true)
                }
                return UIViewController()
            }
            #endif
            let controller = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
            controller.delegate = context.coordinator
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-seed") { controller.directoryURL = .documentsDirectory }
            #endif
            return controller
        case .share(let content, _):
            let controller = UIActivityViewController(activityItems: content, applicationActivities: nil)
            controller.completionWithItemsHandler = { _, completed, _, error in completion(completed && error == nil) }
            return controller
        }
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finish: (Bool) -> Void
        init(_ finish: @escaping (Bool) -> Void) { self.finish = finish }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finish(!urls.isEmpty)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(false) }
    }
}

@MainActor
enum Sharing {
    static func content(format: OutputFormat, code: String, milestone: Int?) -> (items: [Any], file: URL?) {
        let title = milestone.map { L.f("share.milestone", $0) } ?? L.f("share.format", format.rawValue)
        let tags = L.t("share.tags")
        let text = [title, milestone == nil ? code : nil, storeLink?.absoluteString, tags]
            .compactMap { $0 }.joined(separator: "\n")
        guard let storeLink, let qr = verifiedQR(storeLink) else { return ([text], nil) }
        let renderer = ImageRenderer(content: DownloadCard(title: title, code: milestone == nil ? code : nil,
                                                           tags: tags, qr: qr))
        renderer.scale = 3
        guard let png = renderer.uiImage?.pngData(), let rendered = CIImage(data: png),
              codes(in: rendered).contains(storeLink.absoluteString) else { return ([text], nil) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImgConvertCards").appendingPathComponent(UUID().uuidString)
        let file = directory.appendingPathComponent("Image Converter.png")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: file, options: .atomic)
            return ([file, text], directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            return ([text], nil)
        }
    }

    static var storeLink: URL? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String,
              (6...20).contains(id.utf8.count), id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return URL(string: "https://apps.apple.com/app/id\(id)")
    }

    static func verifiedQR(_ url: URL) -> CGImage? {
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(url.absoluteString.utf8)
        generator.correctionLevel = "M"
        guard let result = generator.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        else { return nil }
        let extent = result.extent.insetBy(dx: -32, dy: -32)
        let padded = result.composited(over: CIImage(color: .white).cropped(to: extent))
        guard codes(in: padded).contains(url.absoluteString) else { return nil }
        return CIContext().createCGImage(padded, from: extent)
    }

    private static func codes(in image: CIImage) -> [String] {
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(),
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return detector?.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString } ?? []
    }
}

private struct DownloadCard: View {
    let title: String
    let code: String?
    let tags: String
    let qr: CGImage

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(L.t("app.title")).font(.headline).foregroundStyle(Palette.deep)
            Text(title).font(.largeTitle.weight(.bold)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Image("HeroArt").resizable().scaledToFit().frame(height: 131).frame(maxWidth: .infinity)
            if let code { Text(code).font(.system(.headline, design: .monospaced)) }
            Text(tags).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.deep)
            Image(decorative: qr, scale: 1).resizable().interpolation(.none)
                .frame(width: 94, height: 94).padding(10).background(.white)
        }
        .padding(24)
        .frame(width: 340, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22))
        .padding(6)
        .background(LinearGradient(colors: [Palette.blue, Palette.mint, Palette.orange],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 25))
        .padding(10)
        .background(Palette.paper)
    }
}
