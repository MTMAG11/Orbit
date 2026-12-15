import SwiftUI

/// A pill button that controller and keyboard can reach.
struct FocusButton: View {
    let id: String
    let title: String
    var symbol: String?
    var prominent = false
    var isDefault = false
    let action: () -> Void

    init(_ title: String, id: String, symbol: String? = nil, prominent: Bool = false, isDefault: Bool = false, action: @escaping () -> Void) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.prominent = prominent
        self.isDefault = isDefault
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            if let symbol {
                Label(title, systemImage: symbol)
            } else {
                Text(title)
            }
        }
        .buttonStyle(PillButtonStyle(prominent: prominent))
        .controllerFocus(id, isDefault: isDefault, confirm: action)
    }
}

/// A settings line: press to change, or left/right to step.
struct SettingRow: View {
    let id: String
    let title: String
    let value: String
    var adjust: ((Int) -> Void)?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(value).foregroundStyle(.secondary)
                Image(systemName: adjust == nil ? "chevron.right" : "arrow.left.arrow.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .controllerFocus(id, radius: 14, adjust: adjust, confirm: action)
    }
}

struct Panel<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.bold))
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        }
    }
}
