import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

struct TrackedWindow: Identifiable, Equatable {
    let wid: CGWindowID
    let pid: pid_t
    let bundleID: String
    let appName: String
    let title: String
    let cgBounds: CGRect
    let zIndex: Int
    let isFullyOccluded: Bool

    var id: CGWindowID { wid }
}

struct AppWindowGroup: Identifiable {
    let bundleID: String
    let appName: String
    let icon: NSImage?
    let windows: [TrackedWindow]

    var id: String { bundleID }
}

/// Inspects currently visible macOS application windows using CoreGraphics and
/// enriches window titles via Accessibility (AXUIElement) so Screen Recording
/// permission is not required.
final class WindowInspector {
    private typealias AXUIElementGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private let axGetWindowFn: AXUIElementGetWindowFn?
    private let selfPID = ProcessInfo.processInfo.processIdentifier

    init() {
        let handle = dlopen(nil, RTLD_LAZY)
        if let handle, let sym = dlsym(handle, "_AXUIElementGetWindow") {
            axGetWindowFn = unsafeBitCast(sym, to: AXUIElementGetWindowFn.self)
        } else {
            axGetWindowFn = nil
        }
    }

    static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    struct Snapshot {
        let windows: [TrackedWindow]
        let overlayZIndices: [CGWindowID: Int]
        let isMissionControlActive: Bool
    }

    func captureOnScreenWindows(includeAXTitles: Bool) -> Snapshot {
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return Snapshot(windows: [], overlayZIndices: [:], isMissionControlActive: false)
        }

        var isMissionControlActive = false
        var appCache: [pid_t: NSRunningApplication] = [:]
        var axTitleCache: [pid_t: [CGWindowID: String]] = [:]
        var overlayZIndices: [CGWindowID: Int] = [:]
        var frontOpaqueRects: [CGRect] = []
        let axTrusted = includeAXTitles && AXIsProcessTrusted()

        var results: [TrackedWindow] = []
        results.reserveCapacity(rawList.count)

        for (index, info) in rawList.enumerated() {
            guard
                let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                let widNum = info[kCGWindowNumber as String] as? UInt32,
                let layer = info[kCGWindowLayer as String] as? Int,
                let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                let cgBounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else {
                continue
            }

            // Detect Mission Control: Dock owns full-screen overlay windows on layer 18/20.
            if let ownerName = info[kCGWindowOwnerName as String] as? String,
               ownerName == "Dock",
               layer >= 18,
               cgBounds.width >= 400,
               cgBounds.height >= 300
            {
                isMissionControlActive = true
            }

            guard layer == 0 else { continue }

            // Record our own overlay windows' live z-indices so the engine can verify alignment.
            if pid == selfPID {
                overlayZIndices[widNum] = index
                continue
            }

            guard cgBounds.width >= 60, cgBounds.height >= 40 else { continue }

            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0.01 else { continue }

            let app: NSRunningApplication
            if let cached = appCache[pid] {
                app = cached
            } else if let found = NSRunningApplication(processIdentifier: pid) {
                appCache[pid] = found
                app = found
            } else {
                continue
            }

            guard app.activationPolicy == .regular else { continue }
            guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { continue }

            let appName = app.localizedName
                ?? (info[kCGWindowOwnerName as String] as? String)
                ?? bundleID

            var title = (info[kCGWindowName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if title.isEmpty && axTrusted {
                if axTitleCache[pid] == nil {
                    axTitleCache[pid] = fetchAXTitles(for: pid)
                }
                if let axTitle = axTitleCache[pid]?[widNum], !axTitle.isEmpty {
                    title = axTitle
                }
            }

            let occluded = frontOpaqueRects.contains { frontRect in
                frontRect.insetBy(dx: -1.0, dy: -1.0).contains(cgBounds)
            }

            if alpha > 0.95 {
                frontOpaqueRects.append(cgBounds)
            }

            results.append(
                TrackedWindow(
                    wid: widNum,
                    pid: pid,
                    bundleID: bundleID,
                    appName: appName,
                    title: title,
                    cgBounds: cgBounds,
                    zIndex: index,
                    isFullyOccluded: occluded
                )
            )
        }

        return Snapshot(
            windows: results,
            overlayZIndices: overlayZIndices,
            isMissionControlActive: isMissionControlActive
        )
    }

    private func fetchAXTitles(for pid: pid_t) -> [CGWindowID: String] {
        guard let axGetWindowFn else { return [:] }
        let appElement = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        guard err == .success, let axWindows = value as? [AXUIElement] else {
            return [:]
        }

        var map: [CGWindowID: String] = [:]
        for axWin in axWindows {
            var wid: CGWindowID = 0
            if axGetWindowFn(axWin, &wid) == .success, wid != 0 {
                var titleRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(axWin, kAXTitleAttribute as CFString, &titleRef) == .success,
                   let title = titleRef as? String
                {
                    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        map[wid] = trimmed
                    }
                }
            }
        }
        return map
    }

    /// Resizes and repositions a target window using Accessibility (AXUIElement)
    /// so its outer border fits flush within the screen's visible frame.
    @discardableResult
    func setWindowFrame(pid: pid_t, wid: CGWindowID, cgFrame: CGRect) -> Bool {
        guard AXIsProcessTrusted(), let axGetWindowFn else { return false }

        let appElement = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        guard err == .success, let axWindows = value as? [AXUIElement] else {
            return false
        }

        for axWin in axWindows {
            var candidateWID: CGWindowID = 0
            guard axGetWindowFn(axWin, &candidateWID) == .success, candidateWID == wid else {
                continue
            }

            var origin = cgFrame.origin
            var size = cgFrame.size

            if let posValue = AXValueCreate(.cgPoint, &origin) {
                AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, posValue)
            }
            if let sizeValue = AXValueCreate(.cgSize, &size) {
                AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sizeValue)
            }
            return true
        }
        return false
    }

    /// Converts a Quartz global CGRect (origin top-left of primary screen, Y down)
    /// into a Cocoa NSRect (origin bottom-left of primary screen, Y up).
    static func quartzToCocoa(_ cgRect: CGRect) -> NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cocoaY = primaryHeight - cgRect.origin.y - cgRect.size.height
        return NSRect(
            x: cgRect.origin.x,
            y: cocoaY,
            width: cgRect.size.width,
            height: cgRect.size.height
        )
    }

    /// Converts a Cocoa NSRect (origin bottom-left of primary screen, Y up)
    /// into a Quartz global CGRect (origin top-left of primary screen, Y down).
    static func cocoaToQuartz(_ cocoaRect: NSRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let quartzY = primaryHeight - cocoaRect.origin.y - cocoaRect.size.height
        return CGRect(
            x: cocoaRect.origin.x,
            y: quartzY,
            width: cocoaRect.size.width,
            height: cocoaRect.size.height
        )
    }
}
