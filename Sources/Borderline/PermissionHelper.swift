import AppKit
import ApplicationServices
import SwiftUI

/// Opens Accessibility settings and pins a floating panel with a draggable app icon
/// directly beneath the System Settings content pane until access is granted or Settings closes.
@MainActor
final class PermissionHelper {
    static let shared = PermissionHelper()

    private var panel: NSPanel?
    private var timer: Timer?
    private var sawSettings = false
    private var started = Date()
    private var onGranted: (() -> Void)?

    var isTrusted: Bool { AXIsProcessTrusted() }

    func requestIfNeeded(onGranted: (() -> Void)? = nil) {
        self.onGranted = onGranted
        guard !isTrusted else {
            onGranted?()
            return
        }

        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }

        if panel == nil {
            panel = makePanel()
        }

        sawSettings = false
        started = Date()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func tick() {
        if isTrusted {
            let callback = onGranted
            onGranted = nil
            stop()
            callback?()
            return
        }

        guard let frame = settingsWindowFrame() else {
            // Wait up to 8s for Settings to open; close once Settings closes.
            if sawSettings || Date().timeIntervalSince(started) > 8 {
                stop()
            } else {
                panel?.orderOut(nil)
            }
            return
        }

        sawSettings = true
        place(panel, below: frame)
    }

    /// System Settings' main window in Cocoa coordinates.
    private func settingsWindowFrame() -> NSRect? {
        guard
            let list = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
            ) as? [[String: Any]]
        else { return nil }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for w in list {
            guard
                let owner = w[kCGWindowOwnerName as String] as? String,
                owner == "System Settings" || owner == "System Preferences",
                (w[kCGWindowLayer as String] as? Int) == 0,
                let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                let x = b["X"], let y = b["Y"], let width = b["Width"], let height = b["Height"],
                width > 300, height > 200
            else { continue }
            return NSRect(x: x, y: primaryHeight - y - height, width: width, height: height)
        }
        return nil
    }

    /// Pin under the Settings content pane; tuck inside its bottom edge when there is no room below.
    private func place(_ panel: NSPanel?, below settingsFrame: NSRect) {
        guard let panel else { return }
        let sidebar: CGFloat = min(260, settingsFrame.width * 0.32)
        let contentMidX = settingsFrame.minX + sidebar + (settingsFrame.width - sidebar) / 2
        var origin = NSPoint(
            x: contentMidX - panel.frame.width / 2,
            y: settingsFrame.minY - panel.frame.height - 10
        )

        let screen = NSScreen.screens.first { $0.frame.intersects(settingsFrame) } ?? NSScreen.main
        if let vf = screen?.visibleFrame, origin.y < vf.minY {
            origin.y = settingsFrame.minY + 16
        }

        if panel.frame.origin != origin {
            panel.setFrameOrigin(origin)
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 68),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let host = NSHostingView(rootView: PermissionHelperView(onClose: { [weak self] in
            self?.stop()
        }))

        let fx = NSVisualEffectView()
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 14
        fx.layer?.masksToBounds = true
        fx.layer?.borderWidth = 1
        fx.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor

        host.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            host.topAnchor.constraint(equalTo: fx.topAnchor),
            host.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
        ])

        p.contentView = fx
        p.setContentSize(host.fittingSize)
        p.invalidateShadow()
        return p
    }
}

private struct PermissionHelperView: View {
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            DragAppIcon()
                .frame(width: 44, height: 44)

            Text("Drag Borderline into the list")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 4)
        }
        .padding(.vertical, 12)
        .padding(.leading, 12)
        .padding(.trailing, 14)
        .fixedSize()
    }
}

private struct DragAppIcon: NSViewRepresentable {
    func makeNSView(context: Context) -> DragSourceView { DragSourceView() }
    func updateNSView(_ nsView: DragSourceView, context: Context) {}
}

private final class DragSourceView: NSView, NSDraggingSource {
    private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)

    override func draw(_ dirtyRect: NSRect) {
        icon.draw(in: bounds)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(bounds, contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }
}
