import AppKit
import Foundation

@MainActor
final class SmokeTargetDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var label: NSTextField!
    private var sublabel: NSTextField!
    private var timer: Timer?

    private let outputDir: String
    private var startTime: CFAbsoluteTime = 0
    private var lastTime: CFAbsoluteTime = 0
    private var phase: Double = 0.0
    private var currentTierIndex = 0
    private var tierStartTime: CFAbsoluteTime = 0
    private var capturedInTier = false

    private struct SpeedTier {
        let name: String
        let filename: String
        let omega: Double     // rad/s
        let duration: Double  // seconds
    }

    private let tiers: [SpeedTier] = [
        SpeedTier(name: "1. FAST", filename: "01-fast.png", omega: 2.0, duration: 1.8),
        SpeedTier(name: "2. VERY FAST", filename: "02-very-fast.png", omega: 4.5, duration: 1.8),
        SpeedTier(name: "3. EXTREME", filename: "03-extreme.png", omega: 8.0, duration: 1.8),
        SpeedTier(name: "4. LUDICROUS", filename: "04-ludicrous.png", omega: 12.0, duration: 1.8),
    ]

    private var centerX: CGFloat = 600
    private var centerY: CGFloat = 450
    private var ampX: CGFloat = 340
    private var ampY: CGFloat = 180

    init(outputDir: String) {
        self.outputDir = outputDir
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let winSize = NSSize(width: 380, height: 220)

        centerX = screenFrame.midX - winSize.width / 2
        centerY = screenFrame.midY - winSize.height / 2
        ampX = min(560, (screenFrame.width - winSize.width) * 0.46)
        ampY = min(300, (screenFrame.height - winSize.height) * 0.42)

        window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: centerX, y: centerY), size: winSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Borderline Figure-8 Smoke Test"
        window.backgroundColor = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.15, alpha: 1.0)
        window.isReleasedWhenClosed = false

        let content = NSView(frame: NSRect(origin: .zero, size: winSize))
        label = NSTextField(labelWithString: "Starting Figure-8 Test…")
        label.font = .monospacedSystemFont(ofSize: 20, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 16, y: 112, width: winSize.width - 32, height: 32)
        content.addSubview(label)

        sublabel = NSTextField(labelWithString: "x = A·sin(t), y = B·sin(2t)")
        sublabel.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        sublabel.textColor = NSColor.white.withAlphaComponent(0.75)
        sublabel.alignment = .center
        sublabel.frame = NSRect(x: 16, y: 76, width: winSize.width - 32, height: 24)
        content.addSubview(sublabel)

        window.contentView = content
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Wait 0.6s for Borderline to attach the green border, then begin figure-8 motion.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.beginAnimation()
        }
    }

    private func beginAnimation() {
        startTime = CFAbsoluteTimeGetCurrent()
        lastTime = startTime
        tierStartTime = startTime
        phase = 0.0
        currentTierIndex = 0
        capturedInTier = false

        let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.step()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func step() {
        let now = CFAbsoluteTimeGetCurrent()
        let dt = min(now - lastTime, 0.05)
        lastTime = now

        guard currentTierIndex < tiers.count else {
            timer?.invalidate()
            timer = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NSApp.terminate(nil)
            }
            return
        }

        let tier = tiers[currentTierIndex]
        let elapsedInTier = now - tierStartTime

        phase += tier.omega * dt

        // Classic infinity / figure-8 Lissajous curve:
        // x = cx + ampX * sin(phase)
        // y = cy + ampY * sin(2 * phase)
        let x = centerX + ampX * CGFloat(sin(phase))
        let y = centerY + ampY * CGFloat(sin(2.0 * phase))
        window.setFrameOrigin(NSPoint(x: x, y: y))

        // Instantaneous velocity magnitude in px/s:
        let vx = Double(ampX) * tier.omega * cos(phase)
        let vy = Double(ampY) * 2.0 * tier.omega * cos(2.0 * phase)
        let speed = hypot(vx, vy)

        label.stringValue = tier.name
        sublabel.stringValue = String(format: "speed: %.0f px/s  (ω=%.1f)", speed, tier.omega)

        // Capture full-screen screenshot once per tier around high velocity
        // (after 0.65s into the tier when |cos(phase)| > 0.7, or at 1.4s fallback).
        if !capturedInTier && ((elapsedInTier >= 0.65 && abs(cos(phase)) > 0.7) || elapsedInTier >= 1.4) {
            capturedInTier = true
            captureFullScreen(filename: tier.filename, tierName: tier.name, speed: speed)
        }

        if elapsedInTier >= tier.duration {
            currentTierIndex += 1
            tierStartTime = now
            capturedInTier = false
        }
    }

    private func captureFullScreen(filename: String, tierName: String, speed: Double) {
        let outPath = (outputDir as NSString).appendingPathComponent(filename)
        print(String(format: "Capturing %@ at %.0f px/s -> %@", tierName, speed, outPath))
        fflush(stdout)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = ["-x", outPath]
        try? proc.run()
    }
}

let outputDir = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "/tmp/borderline-smoke"

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = SmokeTargetDelegate(outputDir: outputDir)
    app.delegate = delegate
    app.run()
}
