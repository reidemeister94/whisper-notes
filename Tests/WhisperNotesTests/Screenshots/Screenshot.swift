import AppKit
import SwiftUI
import Testing

/// Renders real views off screen into framed PNGs for the README; `make screenshots` runs it. The windows are never
/// shown: Core Animation draws their layers into a bitmap, so no screen-recording permission is needed.
@MainActor
enum Screenshot {
    /// Where the PNGs go; the suite runs only when it is set.
    nonisolated static let outputDirectory = ProcessInfo.processInfo.environment["WHISPER_NOTES_SCREENSHOTS"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }

    enum Theme: String, CaseIterable {
        case light, dark

        var appearance: NSAppearance? {
            NSAppearance(named: self == .light ? .aqua : .darkAqua)
        }

        /// A color as the theme resolves it.
        func resolve(_ color: NSColor) -> CGColor {
            var resolved = color.cgColor
            appearance?.performAsCurrentDrawingAppearance { resolved = color.cgColor }
            return resolved
        }
    }

    /// Pixels per point, fixed so the output does not depend on the screen of the run.
    static let scale: CGFloat = 2
    /// Room around the window for its shadow.
    static let margin = NSEdgeInsets(top: 28, left: 40, bottom: 52, right: 40)
    static let cornerRadius: CGFloat = 12

    /// A view hosted in its own off-screen window with a transparent background.
    @MainActor
    final class Stage {
        let window: NSWindow
        let theme: Theme

        /// `title` gives the window a title bar with that title; without it the window is borderless.
        init(_ view: some View, size: CGSize, theme: Theme, title: String? = nil) {
            let titled = title != nil
            let style: NSWindow.StyleMask = titled ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : .borderless
            window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
            self.theme = theme
            window.appearance = theme.appearance
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarAppearsTransparent = true
            window.title = title ?? ""
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
        }

        var size: CGSize {
            window.frame.size
        }

        /// The height the title bar and toolbar take at the top.
        var titlebarHeight: CGFloat {
            size.height - window.contentLayoutRect.height
        }

        /// Lets SwiftUI apply pending changes and run its tasks.
        func settle() async {
            for _ in 0 ..< 10 {
                try? await Task.sleep(for: .milliseconds(30))
                Screenshot.spinRunLoop()
            }
            window.contentView?.layoutSubtreeIfNeeded()
        }

        /// The sidebar's glass panel (macOS 26 and later), the first glass view wider than a toolbar button.
        func sidebarGlass() -> NSView? {
            func find(_ view: NSView) -> NSView? {
                if #available(macOS 26, *), view is NSGlassEffectView, view.frame.width > 100 { return view }
                return view.subviews.lazy.compactMap(find).first
            }
            return window.contentView?.superview.flatMap(find)
        }

        /// Core Animation's rendering of the window: with its title bar when titled, else only the view, on clear.
        func image() throws -> CGImage {
            // Layers draw at the screen's scale; on a 1x screen the text would be blurry at 2x.
            try #require(window.backingScaleFactor == Screenshot.scale, "Run on a Retina screen")
            window.displayIfNeeded()
            let view = try #require(window.styleMask.contains(.titled) ? window.contentView?.superview : window.contentView)
            let layer = try #require(view.layer)
            let context = try Screenshot.context(size: size)
            if view.isFlipped {
                context.translateBy(x: 0, y: size.height)
                context.scaleBy(x: 1, y: -1)
            }
            theme.appearance?.performAsCurrentDrawingAppearance { layer.render(in: context) }
            return try #require(context.makeImage())
        }
    }

    /// Writes `<name>-<theme>.png`: the stage in a rounded frame with a hairline border and a soft shadow. A glass
    /// panel's content is invisible to Core Animation's rendering, so `sidebar` is drawn in its place on a plain panel.
    static func write(_ name: String, _ stage: Stage, sidebar: (some View)? = nil as EmptyView?) async throws {
        let theme = stage.theme
        let size = stage.size
        let context = try context(size: size)
        context.setFillColor(theme.resolve(.windowBackgroundColor))
        context.fill(CGRect(origin: .zero, size: size))
        var panel: SidebarPanel?
        if let sidebar, let glass = stage.sidebarGlass() {
            glass.isHidden = true
            let frame = glass.convert(glass.bounds, to: nil)
            let content = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height - stage.titlebarHeight)
            let sideStage = Stage(sidebar, size: content.size, theme: theme)
            await sideStage.settle()
            let shape = CGPath(roundedRect: frame.insetBy(dx: 6, dy: 6), cornerWidth: 12, cornerHeight: 12, transform: nil)
            panel = try SidebarPanel(shape: shape, content: content, image: sideStage.image())
            sideStage.window.close()
            // Under the window, where the title bar is clear, so the traffic lights stay on top.
            fillPanel(shape, in: context, theme: theme)
        }
        try context.draw(stage.image(), in: CGRect(origin: .zero, size: size))
        if let panel {
            // Over the window below the title bar, where the note list runs under the glass.
            context.saveGState()
            context.clip(to: panel.content)
            fillPanel(panel.shape, in: context, theme: theme)
            context.restoreGState()
            context.addPath(panel.shape)
            context.setLineWidth(0.5)
            context.setStrokeColor(CGColor(gray: theme == .light ? 0 : 1, alpha: 0.08))
            context.strokePath()
            context.draw(panel.image, in: panel.content)
        }
        try save(framed(#require(context.makeImage()), size: size, theme: theme), as: "\(name)-\(theme.rawValue).png")
        stage.window.close()
    }

    /// The plain panel drawn in place of the sidebar glass: its rounded shape, the part below the title bar, the sidebar.
    private struct SidebarPanel {
        let shape: CGPath
        let content: CGRect
        let image: CGImage
    }

    private static func fillPanel(_ shape: CGPath, in context: CGContext, theme: Theme) {
        context.addPath(shape)
        context.setFillColor(CGColor(gray: theme == .light ? 0.955 : 0.17, alpha: 1))
        context.fillPath()
    }

    /// Runs the observers that commit SwiftUI's pending updates, which a task sleep alone does not.
    private static func spinRunLoop() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    private static func context(size: CGSize) throws -> CGContext {
        let context = try #require(CGContext(
            data: nil,
            width: Int(size.width * scale),
            height: Int(size.height * scale),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.scaleBy(x: scale, y: scale)
        return context
    }

    private static func framed(_ image: CGImage, size: CGSize, theme: Theme) throws -> CGImage {
        let canvas = CGSize(width: size.width + margin.left + margin.right, height: size.height + margin.top + margin.bottom)
        let context = try context(size: canvas)
        let rect = CGRect(x: margin.left, y: margin.bottom, width: size.width, height: size.height)
        let shape = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: CGColor(gray: 0, alpha: theme == .light ? 0.22 : 0.5))
        context.addPath(shape)
        context.setFillColor(theme.resolve(.windowBackgroundColor))
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(shape)
        context.clip()
        context.draw(image, in: rect)
        context.restoreGState()

        context.addPath(CGPath(
            roundedRect: rect.insetBy(dx: 0.25, dy: 0.25),
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        ))
        context.setLineWidth(0.5)
        context.setStrokeColor(CGColor(gray: theme == .light ? 0 : 1, alpha: theme == .light ? 0.16 : 0.22))
        context.strokePath()
        return try #require(context.makeImage())
    }

    private static func save(_ image: CGImage, as name: String) throws {
        let directory = try #require(outputDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
    }
}
