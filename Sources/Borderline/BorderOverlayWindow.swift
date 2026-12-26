import AppKit
import QuartzCore

/// Transparent, click-through overlay window that renders a crisp colored border
/// around a target window and uses SkyLight for sub-millisecond positioning and z-ordering.
final class BorderOverlayWindow: NSWindow {
    private let borderView: BorderOverlayView
    private var lastQuartzBounds: CGRect = .zero
    private var lastColor: NSColor?
    private var lastBorderWidth: CGFloat = 2.0
    private var isOrderedIn = false

    var cgWindowID: CGWindowID {
        windowNumber > 0 ? CGWindowID(windowNumber) : 0
    }

    init() {
        self.borderView = BorderOverlayView(frame: .zero)
        super.init(
            contentRect: NSRect(x: -10000, y: -10000, width: 100, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .normal
        collectionBehavior = [
            .canJoinAllSpaces,
            .transient,
            .ignoresCycle,
            .fullScreenNone
        ]

        contentView = borderView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Prevent AppKit from pushing the border down below the menubar or clamping it
    /// inside screen bounds when the target window touches a screen edge.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    /// Full update (handles initial show, resizes, color/width changes, and z-order).
    func update(
        targetQuartzBounds: CGRect,
        color: NSColor,
        borderWidth: CGFloat,
        targetWID: CGWindowID,
        needsZOrderUpdate: Bool = true,
        syncAppKitFrame: Bool = false
    ) {
        let sizeChanged = targetQuartzBounds.size != lastQuartzBounds.size
        let originChanged = targetQuartzBounds.origin != lastQuartzBounds.origin
        let styleChanged = lastColor != color || lastBorderWidth != borderWidth

        if sizeChanged || styleChanged || !isOrderedIn {
            let cocoaFrame = WindowInspector.quartzToCocoa(targetQuartzBounds)
            let expandedFrame = cocoaFrame.insetBy(dx: -borderWidth, dy: -borderWidth)
            setFrame(expandedFrame, display: false)
            lastQuartzBounds = targetQuartzBounds

            if styleChanged {
                lastColor = color
                lastBorderWidth = borderWidth
                borderView.configure(color: color, borderWidth: borderWidth)
            } else {
                borderView.updatePathIfNeeded()
            }
        } else if originChanged {
            fastMove(toTargetQuartzOrigin: targetQuartzBounds.origin, borderWidth: borderWidth)
        }

        if syncAppKitFrame && isOrderedIn {
            let cocoaFrame = WindowInspector.quartzToCocoa(targetQuartzBounds)
            let expandedOrigin = cocoaFrame.insetBy(dx: -borderWidth, dy: -borderWidth).origin
            if abs(frame.origin.x - expandedOrigin.x) > 0.5 || abs(frame.origin.y - expandedOrigin.y) > 0.5 {
                setFrameOrigin(expandedOrigin)
            }
            lastQuartzBounds = targetQuartzBounds
        }

        if !isOrderedIn || needsZOrderUpdate {
            order(.above, relativeTo: Int(targetWID))
            isOrderedIn = true
        }
    }

    /// Ultra-fast VSync path: moves the border directly in WindowServer when only
    /// the target window's origin changed (no AppKit layout or CAShapeLayer redraw).
    func fastTrack(targetQuartzBounds: CGRect, borderWidth: CGFloat, targetWID: CGWindowID) {
        guard isOrderedIn else { return }

        if targetQuartzBounds.size != lastQuartzBounds.size {
            let cocoaFrame = WindowInspector.quartzToCocoa(targetQuartzBounds)
            let expandedFrame = cocoaFrame.insetBy(dx: -borderWidth, dy: -borderWidth)
            setFrame(expandedFrame, display: false)
            borderView.updatePathIfNeeded()
            lastQuartzBounds = targetQuartzBounds
            order(.above, relativeTo: Int(targetWID))
            return
        }

        if targetQuartzBounds.origin != lastQuartzBounds.origin {
            fastMove(toTargetQuartzOrigin: targetQuartzBounds.origin, borderWidth: borderWidth)
        }
    }

    private func fastMove(toTargetQuartzOrigin origin: CGPoint, borderWidth: CGFloat) {
        let overlayOrigin = CGPoint(x: origin.x - borderWidth, y: origin.y - borderWidth)
        if SkyLight.shared.hasFastMove, cgWindowID != 0,
           SkyLight.shared.moveWindow(cgWindowID, to: overlayOrigin)
        {
            lastQuartzBounds.origin = origin
        } else {
            let cocoaFrame = WindowInspector.quartzToCocoa(
                CGRect(origin: origin, size: lastQuartzBounds.size)
            )
            let expandedFrame = cocoaFrame.insetBy(dx: -borderWidth, dy: -borderWidth)
            setFrameOrigin(expandedFrame.origin)
            lastQuartzBounds.origin = origin
        }
    }

    func hideOverlay() {
        if isOrderedIn {
            orderOut(nil)
            isOrderedIn = false
            lastQuartzBounds = .zero
        }
    }
}

private final class BorderOverlayView: NSView {
    private let shapeLayer = CAShapeLayer()
    private var currentColor: NSColor = .systemBlue
    private var currentBorderWidth: CGFloat = 2.0
    private var lastBounds: CGRect = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        shapeLayer.fillColor = nil
        shapeLayer.lineJoin = .round
        shapeLayer.lineCap = .round
        layer?.addSublayer(shapeLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updatePathIfNeeded()
    }

    func configure(color: NSColor, borderWidth: CGFloat) {
        currentColor = color
        currentBorderWidth = borderWidth

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shapeLayer.strokeColor = color.cgColor
        shapeLayer.lineWidth = borderWidth
        shapeLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        updatePath(force: true)
        CATransaction.commit()
    }

    func updatePathIfNeeded() {
        guard bounds != lastBounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updatePath(force: false)
        CATransaction.commit()
    }

    private func updatePath(force: Bool) {
        guard force || bounds != lastBounds else { return }
        lastBounds = bounds
        shapeLayer.frame = bounds

        let inset = currentBorderWidth / 2.0
        let strokeRect = bounds.insetBy(dx: inset, dy: inset)
        guard strokeRect.width > 0, strokeRect.height > 0 else {
            shapeLayer.path = nil
            return
        }

        // Standard macOS window corner radius is ~10pt; adding half the border width
        // makes the outer border curve concentrically around the window corners.
        let cornerRadius = min(10.0 + inset, min(strokeRect.width, strokeRect.height) / 2.0)
        shapeLayer.path = CGPath(
            roundedRect: strokeRect,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )
    }
}
