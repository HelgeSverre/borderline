import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

typealias AXUIElementGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

let axGetWindow: AXUIElementGetWindowFn = {
    let h = dlopen(nil, RTLD_LAZY)!
    return unsafeBitCast(dlsym(h, "_AXUIElementGetWindow")!, to: AXUIElementGetWindowFn.self)
}()

struct ChromeTestWindow {
    let label: String
    let titleMarker: String
    let color: String
    let hex: String
    let rect: CGRect // Quartz coordinates (x, y, w, h)
    var wid: CGWindowID = 0
}

func runAppleScript(_ source: String) -> String? {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    proc.arguments = ["-e", source]
    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.standardError = Pipe()
    try? proc.run()
    proc.waitUntilExit()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
}

func chromePID() -> pid_t? {
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first?.processIdentifier
}

func findAXWindow(pid: pid_t, titleContains marker: String) -> (AXUIElement, CGWindowID)? {
    let appEl = AXUIElementCreateApplication(pid)
    var val: CFTypeRef?
    guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &val) == .success,
          let wins = val as? [AXUIElement] else { return nil }
    for win in wins {
        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleRef) == .success,
           let title = titleRef as? String,
           title.contains(marker)
        {
            var wid: CGWindowID = 0
            if axGetWindow(win, &wid) == .success, wid != 0 {
                return (win, wid)
            }
        }
    }
    return nil
}

func raiseAXWindow(_ axWin: AXUIElement) {
    AXUIElementSetAttributeValue(axWin, kAXMainAttribute as CFString, kCFBooleanTrue)
    AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
}

func moveAXWindow(_ axWin: AXUIElement, to origin: CGPoint) {
    var pt = origin
    if let val = AXValueCreate(.cgPoint, &pt) {
        AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, val)
    }
}

func postOverride(wid: CGWindowID, color: String) {
    DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("com.borderline.app.setWindowOverride"),
        object: nil,
        userInfo: ["wid": NSNumber(value: wid), "color": color],
        deliverImmediately: true
    )
}

func clearOverrides() {
    DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("com.borderline.app.clearWindowOverrides"),
        object: nil,
        userInfo: nil,
        deliverImmediately: true
    )
}

func captureScreen(to path: String) {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    proc.arguments = ["-x", path]
    try? proc.run()
    proc.waitUntilExit()
}

struct ZOrderReport {
    let passed: Bool
    let details: String
}

/// Verifies that for every test Chrome window, there is a Borderline layer-0 overlay
/// positioned directly above it (overlayIdx == targetIdx - 1) and whose bounds wrap the
/// Chrome window within tolerance.
func verifyOverlays(windows: [ChromeTestWindow], borderWidth: CGFloat) -> ZOrderReport {
    guard let list = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements],
        kCGNullWindowID
    ) as? [[String: Any]] else {
        return ZOrderReport(passed: false, details: "Failed to query CGWindowListCopyWindowInfo")
    }

    var lines: [String] = []
    var allOK = true

    for tw in windows {
        guard let targetIdx = list.firstIndex(where: { ($0[kCGWindowNumber as String] as? UInt32) == tw.wid }) else {
            allOK = false
            lines.append("  FAIL \(tw.label) (wid=\(tw.wid)): target window not found on screen")
            continue
        }
        guard let tBoundsDict = list[targetIdx][kCGWindowBounds as String] as? [String: Any],
              let tBounds = CGRect(dictionaryRepresentation: tBoundsDict as CFDictionary) else {
            allOK = false
            continue
        }

        // The overlay directly above targetIdx must be at targetIdx - 1 and owned by Borderline.
        let prevIdx = targetIdx - 1
        guard prevIdx >= 0,
              (list[prevIdx][kCGWindowOwnerName as String] as? String) == "Borderline",
              (list[prevIdx][kCGWindowLayer as String] as? Int) == 0,
              let oBoundsDict = list[prevIdx][kCGWindowBounds as String] as? [String: Any],
              let oBounds = CGRect(dictionaryRepresentation: oBoundsDict as CFDictionary)
        else {
            let prevOwner = prevIdx >= 0 ? (list[prevIdx][kCGWindowOwnerName as String] as? String ?? "?") : "none"
            let prevWID = prevIdx >= 0 ? (list[prevIdx][kCGWindowNumber as String] as? UInt32 ?? 0) : 0
            allOK = false
            lines.append("  FAIL \(tw.label) (wid=\(tw.wid) @ z=\(targetIdx)): window above is \(prevOwner) (wid=\(prevWID)), expected Borderline overlay")
            continue
        }

        let expected = tBounds.insetBy(dx: -borderWidth, dy: -borderWidth)
        let maxErr = max(
            abs(oBounds.minX - expected.minX),
            abs(oBounds.minY - expected.minY),
            abs(oBounds.width - expected.width),
            abs(oBounds.height - expected.height)
        )
        if maxErr > 2.0 {
            allOK = false
            lines.append(String(format: "  FAIL %@ (wid=%u @ z=%d): bounds mismatch maxErr=%.1f (overlay=%@, expected=%@)", tw.label, tw.wid, targetIdx, maxErr, "\(oBounds)", "\(expected)"))
        } else {
            lines.append(String(format: "  PASS %@ (wid=%u @ z=%d): overlay @ z=%d, maxErr=%.1fpx", tw.label, tw.wid, targetIdx, prevIdx, maxErr))
        }
    }

    return ZOrderReport(passed: allOK, details: lines.joined(separator: "\n"))
}

// MARK: - Main

let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/borderline-chrome-smoke"
let borderWidth: CGFloat = 3.0

var testWindows = [
    ChromeTestWindow(
        label: "Chrome-1 (RED)",
        titleMarker: "BORDERLINE_SMOKE_1_RED",
        color: "red",
        hex: "#FF453A",
        rect: CGRect(x: 160, y: 110, width: 760, height: 520)
    ),
    ChromeTestWindow(
        label: "Chrome-2 (GREEN)",
        titleMarker: "BORDERLINE_SMOKE_2_GREEN",
        color: "green",
        hex: "#30D158",
        rect: CGRect(x: 260, y: 170, width: 760, height: 520)
    ),
    ChromeTestWindow(
        label: "Chrome-3 (BLUE)",
        titleMarker: "BORDERLINE_SMOKE_3_BLUE",
        color: "blue",
        hex: "#0A84FF",
        rect: CGRect(x: 360, y: 230, width: 760, height: 520)
    ),
]

func closeTestChromeWindows() {
    let script = """
    tell application "Google Chrome"
        set winsToClose to {}
        repeat with w in windows
            try
                set t to title of active tab of w
                if t contains "BORDERLINE_SMOKE_" then
                    set end of winsToClose to w
                end if
            end try
        end repeat
        repeat with w in winsToClose
            try
                close w
            end try
        end repeat
    end tell
    """
    _ = runAppleScript(script)
}

defer {
    clearOverrides()
    closeTestChromeWindows()
}

print("Creating 3 Chrome test windows...")
for tw in testWindows {
    let html = "<!doctype html><html><head><title>\(tw.titleMarker)</title></head><body style='margin:0;height:100vh;display:flex;flex-direction:column;align-items:center;justify-content:center;background:#15171c;color:white;font-family:system-ui;'><div style='font-size:44px;font-weight:800;color:\(tw.hex);'>\(tw.label)</div><div style='margin-top:12px;font-size:18px;opacity:0.7;'>Borderline Multi-Window Cycling Smoke Test</div></body></html>"
    let encoded = html.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
    let url = "data:text/html,\(encoded)"
    let x1 = Int(tw.rect.minX)
    let y1 = Int(tw.rect.minY)
    let x2 = Int(tw.rect.maxX)
    let y2 = Int(tw.rect.maxY)
    let script = """
    tell application "Google Chrome"
        activate
        set w to make new window
        set URL of active tab of w to "\(url)"
        set bounds of w to {\(x1), \(y1), \(x2), \(y2)}
    end tell
    """
    _ = runAppleScript(script)
}

// Give Chrome a moment to render titles.
Thread.sleep(forTimeInterval: 1.0)

guard let pid = chromePID() else {
    fputs("ERROR: Google Chrome is not running.\n", stderr)
    exit(1)
}

var axWins: [AXUIElement] = []
for i in testWindows.indices {
    guard let (axWin, wid) = findAXWindow(pid: pid, titleContains: testWindows[i].titleMarker) else {
        fputs("ERROR: Could not find AXWindow for \(testWindows[i].titleMarker)\n", stderr)
        exit(1)
    }
    testWindows[i].wid = wid
    axWins.append(axWin)
    print("Found \(testWindows[i].label) -> wid=\(wid)")
}

// Assign distinct per-window border colors in Borderline.
for tw in testWindows {
    postOverride(wid: tw.wid, color: tw.color)
}
Thread.sleep(forTimeInterval: 0.4)

var overallPassed = true

let steps: [(name: String, index: Int, screenshot: String, moveTo: CGPoint?)] = [
    ("Step 1: Focus Chrome-1 (RED)", 0, "chrome-01-red.png", nil),
    ("Step 2: Focus Chrome-2 (GREEN)", 1, "chrome-02-green.png", nil),
    ("Step 3: Focus Chrome-3 (BLUE)", 2, "chrome-03-blue.png", nil),
    ("Step 4: Move Chrome-3 (BLUE) while focused", 2, "chrome-04-moved.png", CGPoint(x: 560, y: 120)),
    ("Step 5: Cycle back to Chrome-1 (RED)", 0, "chrome-05-red-again.png", nil),
]

for step in steps {
    print("\n=== \(step.name) ===")
    raiseAXWindow(axWins[step.index])
    if let dest = step.moveTo {
        moveAXWindow(axWins[step.index], to: dest)
    }
    // Wait briefly for AXObserver + WindowServer compositing (well under human perception).
    Thread.sleep(forTimeInterval: 0.2)

    let report = verifyOverlays(windows: testWindows, borderWidth: borderWidth)
    print(report.details)
    if !report.passed {
        overallPassed = false
    }

    let path = (outputDir as NSString).appendingPathComponent(step.screenshot)
    captureScreen(to: path)
    print("  Screenshot: \(path)")
}

print("\nOverall Chrome 3-window cycling smoke test: \(overallPassed ? "PASS" : "FAIL")")
exit(overallPassed ? 0 : 1)
