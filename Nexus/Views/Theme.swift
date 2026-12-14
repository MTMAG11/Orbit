import SwiftUI

enum Theme {
    static let accent = Color(red: 0.36, green: 0.72, blue: 1.0)
    static let cardRadius: CGFloat = 18
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.82)

    /// A stable colour pair for artwork placeholders.
    static func gradient(for id: UUID) -> LinearGradient {
        let hue = Double(id.uuid.0) / 255
        return LinearGradient(
            colors: [Color(hue: hue, saturation: 0.55, brightness: 0.45),
                     Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.16)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}

enum Format {
    static func playtime(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return seconds < 1 ? "Not played" : "Under 1 min" }
        let minutes = Int(seconds) / 60
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func lastPlayed(_ date: Date?) -> String {
        guard let date else { return "Never" }
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

struct Badge: View {
    let text: String
    var tint: Color = .white

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial, in: Capsule())
    }
}

struct Badges: View {
    let profile: LaunchProfile

    var body: some View {
        HStack(spacing: 6) {
            Badge(text: profile.platformLabel)
            // "Stock" only means something next to mods.
            if profile.isModded {
                Badge(text: "Modded", tint: .orange)
            } else if profile.platform == .nxnative {
                Badge(text: "Stock", tint: Theme.accent)
            }
            if case .steam(_, let folder) = profile.target, folder.isEmpty {
                Badge(text: "Not installed", tint: .gray)
            }
        }
    }
}

struct Stat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(1.1)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
        }
    }
}

/// Capsule button used throughout the console interface.
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    /// No background unless chosen or hovered, for segments inside a shared bar.
    var quiet = false

    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration, prominent: prominent, quiet: quiet)
    }

    private struct Pill: View {
        let configuration: Configuration
        let prominent: Bool
        let quiet: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize

        var body: some View {
            configuration.label
                .font((controlSize == .small ? Font.callout : .body).weight(.semibold))
                .foregroundStyle(prominent ? Color.black : Color.white)
                .padding(.horizontal, controlSize == .small ? 12 : 18)
                .padding(.vertical, controlSize == .small ? 5 : 9)
                .background {
                    if prominent {
                        Capsule().fill(Color.white)
                    } else {
                        if !quiet { Capsule().fill(.ultraThinMaterial) }
                        Capsule().fill(Color.white.opacity(hovering ? 0.12 : 0))
                    }
                }
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed ? 0.96 : hovering ? 1.03 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(Theme.spring, value: hovering)
                .onHover { hovering = $0 }
        }
    }
}
