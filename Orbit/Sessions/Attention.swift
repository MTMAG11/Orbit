import AppKit

/// Whether someone is at the game right now.
struct Attention: Sendable {
    /// The app in front, when it is an ordinary app with windows.
    var frontmost: Int32?
    /// Seconds since the last key, mouse or controller input.
    var idleSeconds: TimeInterval = 0

    @MainActor
    static func current(controllers: ControllerManager, since start: Date?) -> Attention {
        let app = NSWorkspace.shared.frontmostApplication
        var idle = CGEventType(rawValue: ~0).map {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        } ?? 0
        if !controllers.pads.isEmpty {
            // Until this game has been heard from a controller, its silence proves nothing.
            if let last = controllers.lastActivity, last >= (start ?? .distantPast) {
                idle = min(idle, Date.now.timeIntervalSince(last))
            } else {
                idle = 0
            }
        }
        // The lock screen counts too: a game behind it is not being played.
        let counts = app?.activationPolicy == .regular || app?.bundleIdentifier == "com.apple.loginwindow"
        return Attention(frontmost: counts ? app?.processIdentifier : nil, idleSeconds: idle)
    }
}
