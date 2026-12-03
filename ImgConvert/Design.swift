import SwiftUI

enum Palette {
    static let blue = Color(rgb: 0x2B7DE9)
    static let deep = Color(rgb: 0x175CB6)
    static let ink = Color(rgb: 0x142944)
    static let muted = Color(rgb: 0x506681)
    static let paper = Color(rgb: 0xF3F7FC)
    static let line = Color(rgb: 0xDCE7F3)
    static let orange = Color(rgb: 0xFF9F43)
    static let mint = Color(rgb: 0x3CC6A0)
    static let coral = Color(rgb: 0xEE786B)
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

extension OutputFormat {
    var tint: Color {
        switch self {
        case .jpg: return Palette.blue
        case .png: return Palette.mint
        case .heic: return Palette.orange
        case .pdf: return Palette.coral
        case .tiff: return Palette.deep
        case .gif: return Palette.mint
        case .bmp: return Palette.muted
        }
    }

    var symbol: String {
        switch self {
        case .jpg: return "photo"
        case .png: return "square.on.square"
        case .heic: return "camera"
        case .pdf: return "doc.richtext"
        case .tiff: return "printer"
        case .gif: return "sparkles"
        case .bmp: return "square.grid.3x3"
        }
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(.white, in: RoundedRectangle(cornerRadius: 19))
            .overlay { RoundedRectangle(cornerRadius: 19).strokeBorder(Palette.line) }
            .shadow(color: Palette.ink.opacity(0.07), radius: 12, x: 0, y: 4)
    }
}

struct IconBadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 38

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .frame(width: size, height: size)
            .background(tint.opacity(0.24), in: Circle())
            .accessibilityHidden(true)
    }
}

struct ActionLabel: View {
    let title: String
    let symbol: String
    var primary = false

    var body: some View {
        Label(title, systemImage: symbol)
            .font(primary ? .title3.bold() : .subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: primary ? 52 : 44)
            .foregroundStyle(primary ? .white : Palette.deep)
            .background(primary ? Palette.blue : Palette.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct IconControl: View {
    let label: String
    let symbol: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .foregroundStyle(Palette.deep)
                .background(.white, in: RoundedRectangle(cornerRadius: 13))
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(Palette.line) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

struct SectionHeading: View {
    let title: String
    var body: some View {
        Text(title).font(.headline).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
    }
}

struct StatusPill: View {
    let title: String
    let good: Bool

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 5)
            .foregroundStyle(Palette.ink)
            .background((good ? Palette.mint : Palette.orange).opacity(0.22), in: Capsule())
    }
}

struct IconRow<Accessory: View>: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    @ViewBuilder var accessory: Accessory
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                              : AnyLayout(HStackLayout(alignment: .center))
        layout {
            HStack(alignment: .center, spacing: 10) {
                IconBadge(symbol: symbol, tint: tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    Text(detail).font(.caption).foregroundStyle(Palette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            accessory
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}

struct Page<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) { content }
                .frame(maxWidth: 520)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
        }
        .background(Palette.paper.ignoresSafeArea())
        .foregroundStyle(Palette.ink)
        .buttonStyle(.plain)
    }
}
