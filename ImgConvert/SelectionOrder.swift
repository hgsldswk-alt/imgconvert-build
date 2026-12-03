import SwiftUI

@MainActor
struct SelectionOrder: View {
    @ObservedObject var model: AppModel
    let close: () -> Void
    private var pdf: Bool { model.options.format == .pdf }

    var body: some View {
        Page {
            HStack {
                Text(L.t(pdf ? "home.order" : "home.importReview")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                IconControl(label: L.t("common.done"), symbol: "checkmark", id: "order.done", action: close)
            }
            if pdf { Text(L.t("home.order.detail")).font(.subheadline).foregroundStyle(Palette.muted) }
            Card {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.inputs.enumerated()), id: \.element.id) { index, item in
                        if index != 0 { Divider() }
                        HStack(spacing: 8) {
                            Text("\(index + 1)").font(.subheadline.monospacedDigit())
                                .foregroundStyle(Palette.deep)
                                .accessibilityLabel(pdf ? L.f("home.order.page", index + 1) : String(index + 1))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).font(.subheadline)
                                if let issue = item.importIssue {
                                    Text(L.t("error.\(issue.rawValue)")).font(.caption).foregroundStyle(Palette.muted)
                                }
                            }
                            Spacer(minLength: 2)
                            if pdf {
                                IconControl(label: L.t("home.order.up"), symbol: "arrow.up", id: "order.up.\(index)") {
                                    model.inputs.swapAt(index, index - 1)
                                }
                                .disabled(index == 0)
                                IconControl(label: L.t("home.order.down"), symbol: "arrow.down", id: "order.down.\(index)") {
                                    model.inputs.swapAt(index, index + 1)
                                }
                                .disabled(index + 1 >= model.inputs.count)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }
}
