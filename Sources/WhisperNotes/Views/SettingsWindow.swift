import AppKit
import SwiftUI

/// Settings belongs to the main window: closing the last main window closes Settings too, so Settings never stays
/// on screen alone while the app lives on in the menu bar.
@MainActor
public enum SettingsWindow {
    /// The Settings window, recorded by `Tracker` when the Settings view joins it.
    private weak static var window: NSWindow?
    private static var observer: NSObjectProtocol?

    /// True when the closing window is the last main window, given the identifiers of the open windows,
    /// the closing one included.
    nonisolated static func closesWithMainWindow(closing: String, remaining: [String]) -> Bool {
        guard isMain(closing) else { return false }
        return remaining.filter(isMain).count == 1
    }

    public static func closeWithMainWindow() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { notification in
            let closing = (notification.object as? NSWindow)?.identifier?.rawValue
            MainActor.assumeIsolated { closeSettings(after: closing) }
        }
    }

    private static func closeSettings(after closing: String?) {
        guard let closing, let window, window.isVisible else { return }
        let open = NSApp.windows.filter { $0.isVisible || $0.isMiniaturized || $0.identifier?.rawValue == closing }
        guard closesWithMainWindow(closing: closing, remaining: open.compactMap { $0.identifier?.rawValue }) else { return }
        window.close()
    }

    private nonisolated static func isMain(_ identifier: String) -> Bool {
        identifier.hasPrefix(QuickCaptureMenu.mainWindowID)
    }

    /// An empty view in the Settings view's background that records the window it joins.
    public struct Tracker: NSViewRepresentable {
        public init() {}
        public func makeNSView(context _: Context) -> NSView { TrackingView() }
        public func updateNSView(_: NSView, context _: Context) {}
    }

    private final class TrackingView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { SettingsWindow.window = window }
        }
    }
}
