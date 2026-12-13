import AppKit

/// Only observe Fn edges for diagnostics. Never change the user's input source.
final class PreferredInputSourceMonitor {
    private var monitor: Any?
    private(set) var functionKeyIsPressedForDiagnostics = false

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.functionKeyIsPressedForDiagnostics = event.modifierFlags.contains(.function)
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        functionKeyIsPressedForDiagnostics = false
    }
}
