import AppKit
@preconcurrency import GameController
import Observation

struct PadInfo: Identifiable, Equatable {
    var id: ObjectIdentifier
    var name: String
    var connection: String?
    var isNintendo: Bool

    var summary: String { connection.map { "\(name) • \($0)" } ?? name }
}

/// Watches controllers and turns their input into `InputAction`s.
@MainActor
@Observable
final class ControllerManager {
    private(set) var pads: [PadInfo] = []
    /// Shown in Settings so the mapping can be checked.
    private(set) var lastInput = "Nothing pressed yet"

    /// When a controller was last used, in any app.
    @ObservationIgnored private(set) var lastActivity: Date?

    var onAction: (InputAction) -> Void = { _ in }
    var settings: () -> AppSettings = { AppSettings() }

    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var repeats: [ObjectIdentifier: (InputAction, Task<Void, Never>)] = [:]

    var hasBluetoothPad: Bool { pads.contains { $0.connection == "Bluetooth" } }

    func start() {
        guard observers.isEmpty else { return }
        // Input in a game still says someone is there. Actions are only taken when Nexus is in front.
        GCController.shouldMonitorBackgroundEvents = true
        let center = NotificationCenter.default
        observers = [NSNotification.Name.GCControllerDidConnect, .GCControllerDidDisconnect].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    private func refresh() {
        let controllers = GCController.controllers()
        let connected = Set(controllers.map { ObjectIdentifier($0) })
        for (id, held) in repeats where !connected.contains(id) {
            held.1.cancel()
            repeats[id] = nil
        }
        pads = controllers.map { controller in
            let name = controller.vendorName ?? controller.productCategory
            let kind = "\(controller.productCategory) \(name)".lowercased()
            return PadInfo(
                id: ObjectIdentifier(controller),
                name: name,
                connection: ControllerTransport.connection(productCategory: controller.productCategory, name: name),
                isNintendo: kind.contains("switch") || kind.contains("joy-con") || kind.contains("nintendo")
            )
        }
        controllers.forEach(attach)
    }

    private func attach(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        let direction: (GCControllerDirectionPad, Float, Float) -> Void = { [weak self, weak controller] _, _, _ in
            MainActor.assumeIsolated {
                guard let self, let controller else { return }
                self.directionChanged(controller)
            }
        }
        pad.valueChangedHandler = { [weak self] _, element in
            MainActor.assumeIsolated {
                // Resting sticks drift a little.
                let used = switch element {
                case let button as GCControllerButtonInput: button.isPressed
                case let stick as GCControllerDirectionPad: max(abs(stick.xAxis.value), abs(stick.yAxis.value)) > 0.3
                default: false
                }
                if used { self?.lastActivity = .now }
            }
        }
        pad.dpad.valueChangedHandler = direction
        pad.leftThumbstick.valueChangedHandler = direction

        var buttons: [(GCControllerButtonInput, PadButton?, InputAction?)] = [
            (pad.buttonA, .bottom, nil), (pad.buttonB, .right, nil),
            (pad.buttonX, .left, nil), (pad.buttonY, .top, nil),
            (pad.buttonMenu, .menu, nil),
            (pad.leftShoulder, nil, .previousTab), (pad.rightShoulder, nil, .nextTab),
        ]
        if let options = pad.buttonOptions { buttons.append((options, .options, nil)) }

        for (button, position, fixed) in buttons {
            button.pressedChangedHandler = { [weak self, weak controller] input, _, pressed in
                MainActor.assumeIsolated {
                    guard pressed, let self, let controller, NSApp.isActive else { return }
                    self.lastInput = "\(input.localizedName ?? "Button") on \(controller.vendorName ?? "controller")"
                    if let action = fixed ?? position.flatMap({ self.action(for: $0, on: controller) }) {
                        self.onAction(action)
                    }
                }
            }
        }
    }

    /// The user's mapping wins; otherwise confirm and back follow the printed labels.
    private func action(for position: PadButton, on controller: GCController) -> InputAction? {
        let mapping = settings().buttonMapping
        if let chosen = InputAction.remappable.first(where: { mapping[$0.rawValue] == position }) {
            return chosen
        }
        let defaults = Self.defaultMapping(for: controller)
        guard let action = defaults[position], (mapping[action.rawValue] ?? .automatic) == .automatic else { return nil }
        return action
    }

    private static func defaultMapping(for controller: GCController) -> [PadButton: InputAction] {
        var confirm = PadButton.bottom
        var back = PadButton.right
        // Nintendo prints A on the right. Trust the element's own label where it gives one.
        let isNintendo = (controller.vendorName ?? controller.productCategory).lowercased().contains("pro controller")
            || controller.productCategory.lowercased().contains("switch")
        if isNintendo, let bottom = controller.extendedGamepad?.buttonA.localizedName, !bottom.hasPrefix("A") {
            (confirm, back) = (.right, .bottom)
        }
        return [confirm: .confirm, back: .back, .left: .details, .top: .favorite, .menu: .settings]
    }

    private func directionChanged(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        let id = ObjectIdentifier(controller)
        let threshold = Float(settings().stickThreshold)
        let x = pad.leftThumbstick.xAxis.value
        let y = pad.leftThumbstick.yAxis.value

        let action: InputAction? = if pad.dpad.left.isPressed { .left }
            else if pad.dpad.right.isPressed { .right }
            else if pad.dpad.up.isPressed { .up }
            else if pad.dpad.down.isPressed { .down }
            else if abs(x) > threshold && abs(x) >= abs(y) { x > 0 ? .right : .left }
            else if abs(y) > threshold { y > 0 ? .up : .down }
            else { nil }

        // Only a new direction acts; holding it repeats after a pause.
        guard repeats[id]?.0 != action else { return }
        repeats[id]?.1.cancel()
        repeats[id] = nil
        guard let action, NSApp.isActive else { return }

        lastInput = "Direction \(action.rawValue) on \(controller.vendorName ?? "controller")"
        onAction(action)
        let interval = settings().repeatInterval
        repeats[id] = (action, Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.4))
            while !Task.isCancelled && NSApp.isActive {
                self?.onAction(action)
                try? await Task.sleep(for: .seconds(interval))
            }
        })
    }
}
