import Observation
import SwiftUI

/// Console-style focus. Every controllable view registers itself; direction input moves to the
/// nearest neighbour on screen. Controller and keyboard share it.
@MainActor
@Observable
final class FocusCoordinator {
    struct Item {
        var id: String
        var level: Int
        var isDefault: Bool
        var confirm: () -> Void
        var details: (() -> Void)?
        var adjust: ((Int) -> Void)?
        var onFocus: (() -> Void)?
    }

    private(set) var focusedID: String?
    var showsRing = false
    /// Which layer takes input: 0 screen, 1 overlay, 2 dialog.
    var activeLevel = 0

    @ObservationIgnored private var items: [UUID: Item] = [:]
    @ObservationIgnored private var frames: [UUID: CGRect] = [:]

    func register(_ token: UUID, _ item: Item) { items[token] = item }
    func setFrame(_ token: UUID, _ frame: CGRect) { frames[token] = frame }

    func remove(_ token: UUID) {
        items[token] = nil
        frames[token] = nil
    }

    private var candidates: [(item: Item, frame: CGRect)] {
        items.compactMap { token, item in
            guard item.level == activeLevel, let frame = frames[token] else { return nil }
            return (item, frame)
        }
    }

    private var current: (item: Item, frame: CGRect)? {
        candidates.first { $0.item.id == focusedID }
    }

    /// Picks a starting point when the focused view is gone.
    func ensureFocus() {
        guard current == nil else { return }
        let all = candidates
        let pick = all.first { $0.item.isDefault }
            ?? all.min { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
        focusedID = pick?.item.id
    }

    func reset() { focusedID = nil }

    func focus(_ id: String) { focusedID = id }

    func move(_ action: InputAction) {
        guard let start = current else {
            ensureFocus()
            return
        }
        let horizontal = action == .left || action == .right
        if horizontal, let adjust = start.item.adjust {
            adjust(action == .right ? 1 : -1)
            return
        }
        let origin = CGPoint(x: start.frame.midX, y: start.frame.midY)
        var best: (Item, CGFloat)?
        for candidate in candidates where candidate.item.id != start.item.id {
            let dx = candidate.frame.midX - origin.x
            let dy = candidate.frame.midY - origin.y
            let ahead: CGFloat = switch action {
            case .left: -dx
            case .right: dx
            case .up: -dy
            default: dy
            }
            guard ahead > 4 else { continue }
            // Prefer neighbours that overlap on the other axis.
            let gap = horizontal
                ? max(0, max(candidate.frame.minY - start.frame.maxY, start.frame.minY - candidate.frame.maxY))
                : max(0, max(candidate.frame.minX - start.frame.maxX, start.frame.minX - candidate.frame.maxX))
            let score = ahead + gap * 4 + abs(horizontal ? dy : dx) * 0.3
            if best == nil || score < best!.1 { best = (candidate.item, score) }
        }
        if let item = best?.0 {
            focusedID = item.id
            item.onFocus?()
        }
    }

    func confirm() {
        ensureFocus()
        current?.item.confirm()
    }

    func details() {
        current?.item.details?()
    }
}

extension EnvironmentValues {
    @Entry var focusLevel = 0
}

private struct ControllerFocus: ViewModifier {
    let id: String
    let isDefault: Bool
    let radius: CGFloat?
    let confirm: () -> Void
    let details: (() -> Void)?
    let adjust: ((Int) -> Void)?
    let onFocus: (() -> Void)?

    @Environment(FocusCoordinator.self) private var focus
    @Environment(\.focusLevel) private var level
    @State private var token = UUID()

    func body(content: Content) -> some View {
        let _ = focus.register(token, .init(id: id, level: level, isDefault: isDefault, confirm: confirm,
                                            details: details, adjust: adjust, onFocus: onFocus))
        let focused = focus.showsRing && focus.focusedID == id && focus.activeLevel == level
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius ?? 100)
                    .strokeBorder(Theme.accent, lineWidth: focused ? 3 : 0)
                    .padding(-4)
                    .allowsHitTesting(false)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { focus.setFrame(token, $0) }
            .onDisappear { focus.remove(token) }
            .id(id)
    }
}

extension View {
    /// Makes a view reachable by controller and keyboard.
    func controllerFocus(_ id: String, isDefault: Bool = false, radius: CGFloat? = nil,
                         details: (() -> Void)? = nil, adjust: ((Int) -> Void)? = nil,
                         onFocus: (() -> Void)? = nil, confirm: @escaping () -> Void) -> some View {
        modifier(ControllerFocus(id: id, isDefault: isDefault, radius: radius, confirm: confirm,
                                 details: details, adjust: adjust, onFocus: onFocus))
    }
}
