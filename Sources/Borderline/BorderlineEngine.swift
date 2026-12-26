import AppKit
import ApplicationServices
import Combine
import CoreVideo
import Foundation

enum WindowOverride: Equatable {
    case color(String)
    case disabled
}

@MainActor
final class BorderlineEngine: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Keys.isEnabled)
            updateSyncTimer()
            syncBordersNow()
        }
    }

    @Published var borderWidth: CGFloat {
        didSet {
            UserDefaults.standard.set(Double(borderWidth), forKey: Keys.borderWidth)
            lastShrinkAttemptFrame.removeAll()
            syncBordersNow()
        }
    }

    /// Persisted per-app default colors: [bundleIdentifier: colorID]
    @Published var appColors: [String: String] {
        didSet {
            UserDefaults.standard.set(appColors, forKey: Keys.appColors)
            updateSyncTimer()
            syncBordersNow()
        }
    }

    /// Session-scoped per-window overrides: [CGWindowID: WindowOverride]
    @Published var windowOverrides: [CGWindowID: WindowOverride] = [:] {
        didSet {
            updateSyncTimer()
            syncBordersNow()
        }
    }

    @Published private(set) var appGroups: [AppWindowGroup] = []
    @Published private(set) var isAccessibilityTrusted: Bool = false

    private struct ShrunkWindowRecord {
        let pid: pid_t
        let originalQuartz: CGRect
        var lastShrunkQuartz: CGRect
    }

    private let inspector = WindowInspector()
    private var overlays: [CGWindowID: BorderOverlayWindow] = [:]
    private var visibleStyledWIDs: Set<CGWindowID> = []
    private var shrunkWindows: [CGWindowID: ShrunkWindowRecord] = [:]
    private var lastShrinkAttemptFrame: [CGWindowID: CGRect] = [:]
    private var displayLink: CVDisplayLink?
    private let motionQueue = DispatchQueue(label: "com.borderline.motion", qos: .userInteractive)
    private let motionTimerLock = NSLock()
    nonisolated(unsafe) private var motionTimer: DispatchSourceTimer?
    private var dragEventMonitor: Any?
    private var reconcileTimer: Timer?
    private var trustPollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var axObservers: [pid_t: AXObserver] = [:]
    private var iconCache: [String: NSImage] = [:]
    private final class FastTrackState: @unchecked Sendable {
        struct Entry {
            let targetWID: CGWindowID
            let overlayWID: CGWindowID
            var lastOrigin: CGPoint
            let lastSize: CGSize
        }

        private let lock = NSLock()
        private var entries: [Entry] = []
        private var borderWidth: CGFloat = 2.0
        private var enabled: Bool = true
        private var resizeDispatchPending = false
        private var lastMoveTime: CFAbsoluteTime = 0

        struct StepResult {
            let moved: Bool
            let needsResizeDispatch: Bool
        }

        var isRecentlyMoving: Bool {
            lock.lock()
            let dt = CFAbsoluteTimeGetCurrent() - lastMoveTime
            lock.unlock()
            return dt < 0.25
        }

        func update(entries: [Entry], borderWidth: CGFloat, enabled: Bool) {
            lock.lock()
            self.entries = entries
            self.borderWidth = borderWidth
            self.enabled = enabled
            lock.unlock()
        }

        /// Runs directly on the CVDisplayLink / high-rate motion thread with zero MainActor hop.
        func stepDirectMove() -> StepResult {
            guard SkyLight.shared.hasFastMove else {
                return StepResult(moved: false, needsResizeDispatch: false)
            }

            lock.lock()
            guard enabled, !entries.isEmpty else {
                lock.unlock()
                return StepResult(moved: false, needsResizeDispatch: false)
            }
            var localEntries = entries
            let bw = borderWidth
            lock.unlock()

            var needsResize = false
            var originsUpdated = false

            for i in localEntries.indices {
                let entry = localEntries[i]
                guard let bounds = SkyLight.shared.windowBounds(for: entry.targetWID) else {
                    continue
                }
                if bounds.size != entry.lastSize {
                    needsResize = true
                    continue
                }
                if bounds.origin != entry.lastOrigin {
                    let overlayOrigin = CGPoint(x: bounds.origin.x - bw, y: bounds.origin.y - bw)
                    if SkyLight.shared.moveWindow(entry.overlayWID, to: overlayOrigin) {
                        localEntries[i].lastOrigin = bounds.origin
                        originsUpdated = true
                    }
                }
            }

            if originsUpdated {
                let now = CFAbsoluteTimeGetCurrent()
                lock.lock()
                lastMoveTime = now
                if entries.count == localEntries.count {
                    for i in entries.indices where entries[i].targetWID == localEntries[i].targetWID {
                        entries[i].lastOrigin = localEntries[i].lastOrigin
                    }
                }
                lock.unlock()
            }

            var shouldDispatchResize = false
            if needsResize {
                lock.lock()
                shouldDispatchResize = !resizeDispatchPending
                if shouldDispatchResize { resizeDispatchPending = true }
                lock.unlock()
            }
            return StepResult(moved: originsUpdated, needsResizeDispatch: shouldDispatchResize)
        }

        func finishResizeDispatch() {
            lock.lock()
            resizeDispatchPending = false
            lock.unlock()
        }
    }

    private let fastTrackState = FastTrackState()

    private enum Keys {
        static let isEnabled = "borderline.isEnabled"
        static let borderWidth = "borderline.borderWidth"
        static let appColors = "borderline.appColors"
    }

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Keys.isEnabled) != nil {
            self.isEnabled = defaults.bool(forKey: Keys.isEnabled)
        } else {
            self.isEnabled = true
        }

        let savedWidth = defaults.double(forKey: Keys.borderWidth)
        self.borderWidth = savedWidth > 0 ? CGFloat(savedWidth) : 2.0
        self.appColors = defaults.dictionary(forKey: Keys.appColors) as? [String: String] ?? [:]
        self.isAccessibilityTrusted = WindowInspector.isAccessibilityTrusted(prompt: false)

        setupWorkspaceObservers()
        setupDistributedTestObservers()
        updateSyncTimer()
        startTrustPollingIfNeeded()
        syncBordersNow()
    }

    deinit {
        if let link = displayLink {
            CVDisplayLinkStop(link)
        }
        motionTimer?.cancel()
        if let dragMonitor = dragEventMonitor {
            NSEvent.removeMonitor(dragMonitor)
        }
        reconcileTimer?.invalidate()
        trustPollTimer?.invalidate()
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        for obs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        for observer in axObservers.values {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(observer),
                .commonModes
            )
        }
    }

    // MARK: - Rule Resolution & Mutation

    func effectiveColor(for wid: CGWindowID, bundleID: String) -> BorderColor? {
        if let override = windowOverrides[wid] {
            switch override {
            case .color(let colorID):
                return BorderColor.byID(colorID)
            case .disabled:
                return nil
            }
        }
        if let appColorID = appColors[bundleID] {
            return BorderColor.byID(appColorID)
        }
        return nil
    }

    func isWindowOverridden(_ wid: CGWindowID) -> Bool {
        windowOverrides[wid] != nil
    }

    func toggleAppColor(_ color: BorderColor, for bundleID: String) {
        if appColors[bundleID] == color.id {
            appColors.removeValue(forKey: bundleID)
        } else {
            appColors[bundleID] = color.id
        }
    }

    func clearAppColor(for bundleID: String) {
        appColors.removeValue(forKey: bundleID)
    }

    func toggleWindowColor(_ color: BorderColor, for window: TrackedWindow) {
        let current = effectiveColor(for: window.wid, bundleID: window.bundleID)
        let appDefaultID = appColors[window.bundleID]

        if current?.id == color.id {
            // Clicking the active color turns the border off for this window.
            if appDefaultID != nil {
                windowOverrides[window.wid] = .disabled
            } else {
                windowOverrides.removeValue(forKey: window.wid)
            }
        } else {
            if appDefaultID == color.id {
                // Matches app default — remove redundant override.
                windowOverrides.removeValue(forKey: window.wid)
            } else {
                windowOverrides[window.wid] = .color(color.id)
            }
        }
    }

    func clearWindowColor(for window: TrackedWindow) {
        if appColors[window.bundleID] != nil {
            if windowOverrides[window.wid] == .disabled {
                // Already disabled; clicking clear again restores inheritance or stays off.
                windowOverrides[window.wid] = .disabled
            } else {
                windowOverrides[window.wid] = .disabled
            }
        } else {
            windowOverrides.removeValue(forKey: window.wid)
        }
    }

    func clearAllWindowOverrides() {
        windowOverrides.removeAll()
    }

    func openAccessibilitySetup() {
        PermissionHelper.shared.requestIfNeeded { [weak self] in
            self?.refreshAccessibilityStatus()
        }
        startTrustPollingIfNeeded()
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func refreshAccessibilityStatus() {
        let trusted = WindowInspector.isAccessibilityTrusted(prompt: false)
        if trusted != isAccessibilityTrusted {
            isAccessibilityTrusted = trusted
            if trusted {
                trustPollTimer?.invalidate()
                trustPollTimer = nil
                lastShrinkAttemptFrame.removeAll()
                refreshWindowListForUI()
            }
        }
    }

    private func startTrustPollingIfNeeded() {
        guard !isAccessibilityTrusted, trustPollTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAccessibilityStatus()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        trustPollTimer = timer
    }

    // MARK: - Popover Refresh

    func refreshWindowListForUI() {
        refreshAccessibilityStatus()
        let snapshot = inspector.captureOnScreenWindows(includeAXTitles: true)
        rebuildAppGroups(from: snapshot.windows)
        applyOverlays(from: snapshot)
    }

    private func rebuildAppGroups(from windows: [TrackedWindow]) {
        var order: [String] = []
        var grouped: [String: [TrackedWindow]] = [:]
        var names: [String: String] = [:]

        for win in windows {
            if grouped[win.bundleID] == nil {
                order.append(win.bundleID)
                grouped[win.bundleID] = []
                names[win.bundleID] = win.appName
            }
            grouped[win.bundleID]?.append(win)
        }

        appGroups = order.map { bundleID in
            let wins = grouped[bundleID] ?? []
            let appName = names[bundleID] ?? bundleID
            let icon = resolveIcon(for: bundleID, pid: wins.first?.pid)
            return AppWindowGroup(
                bundleID: bundleID,
                appName: appName,
                icon: icon,
                windows: wins
            )
        }
    }

    private func resolveIcon(for bundleID: String, pid: pid_t?) -> NSImage? {
        if let cached = iconCache[bundleID] {
            return cached
        }
        if let pid, let app = NSRunningApplication(processIdentifier: pid), let icon = app.icon {
            iconCache[bundleID] = icon
            return icon
        }
        return nil
    }

    // MARK: - Border Sync Loop

    private var hasAnyActiveRules: Bool {
        !appColors.isEmpty || windowOverrides.values.contains {
            if case .color = $0 { return true }
            return false
        }
    }

    private func updateSyncTimer() {
        stopDisplayLink()
        stopMotionBurstTimer()
        stopDragMonitor()
        reconcileTimer?.invalidate()
        reconcileTimer = nil

        guard isEnabled && hasAnyActiveRules else { return }

        // VSync DisplayLink (60/120 Hz) + adaptive 500 Hz motion burst + global drag monitor.
        startDisplayLink()
        startDragMonitor()

        // Lightweight structural & z-order reconciliation (~10 Hz) to detect
        // new/closed windows, Mission Control, and edge-shrink opportunities.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncBordersNow()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        reconcileTimer = timer
    }

    private func startDragMonitor() {
        guard dragEventMonitor == nil else { return }
        dragEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            self?.runDirectFastStep()
        }
    }

    private func stopDragMonitor() {
        if let monitor = dragEventMonitor {
            NSEvent.removeMonitor(monitor)
            dragEventMonitor = nil
        }
    }

    nonisolated private func startMotionBurstTimerIfNeeded() {
        motionTimerLock.lock()
        if motionTimer != nil {
            motionTimerLock.unlock()
            return
        }
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: motionQueue)
        timer.schedule(deadline: .now() + .milliseconds(2), repeating: .milliseconds(2), leeway: .microseconds(250))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let result = self.fastTrackState.stepDirectMove()
            if result.needsResizeDispatch {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.fastTrackState.finishResizeDispatch()
                    self.fastSyncPositions()
                }
            }
            if !result.moved && !self.fastTrackState.isRecentlyMoving {
                self.stopMotionBurstTimer()
            }
        }
        motionTimer = timer
        motionTimerLock.unlock()
        timer.resume()
    }

    nonisolated private func stopMotionBurstTimer() {
        motionTimerLock.lock()
        let timer = motionTimer
        motionTimer = nil
        motionTimerLock.unlock()
        timer?.cancel()
    }

    nonisolated private func runDirectFastStep() {
        let result = fastTrackState.stepDirectMove()
        if result.moved {
            startMotionBurstTimerIfNeeded()
        }
        if result.needsResizeDispatch {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.fastTrackState.finishResizeDispatch()
                self.fastSyncPositions()
            }
        }
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        var link: CVDisplayLink?
        guard CVDisplayLinkCreateWithActiveCGDisplays(&link) == kCVReturnSuccess, let link else {
            return
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: CVDisplayLinkOutputCallback = { _, _, _, _, _, userInfo in
            guard let userInfo else { return kCVReturnSuccess }
            let engine = Unmanaged<BorderlineEngine>.fromOpaque(userInfo).takeUnretainedValue()
            engine.scheduleFastSyncFromDisplayLink()
            return kCVReturnSuccess
        }

        CVDisplayLinkSetOutputCallback(link, callback, selfPtr)
        CVDisplayLinkStart(link)
        displayLink = link
    }

    private func stopDisplayLink() {
        if let link = displayLink {
            CVDisplayLinkStop(link)
            displayLink = nil
        }
    }

    nonisolated private func scheduleFastSyncFromDisplayLink() {
        // Pure position moves execute directly on the CVDisplayLink thread via SkyLight,
        // and kick in the 500 Hz motion burst timer while any window is actively moving.
        runDirectFastStep()
    }

    /// Runs on every VSync frame (60/120 Hz): queries only the currently visible
    /// bordered windows via SLSGetWindowBounds and moves overlays via SLSMoveWindow.
    private func fastSyncPositions() {
        guard isEnabled, !visibleStyledWIDs.isEmpty, SkyLight.shared.hasFastMove else { return }

        for wid in visibleStyledWIDs {
            guard let overlay = overlays[wid],
                  let bounds = SkyLight.shared.windowBounds(for: wid)
            else { continue }

            overlay.fastTrack(
                targetQuartzBounds: bounds,
                borderWidth: borderWidth,
                targetWID: wid
            )
        }
    }

    private func setupWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ]

        for name in names {
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncBordersNow()
                }
            }
            workspaceObservers.append(token)
        }
    }

    private func setupDistributedTestObservers() {
        let dnc = DistributedNotificationCenter.default()

        let setToken = dnc.addObserver(
            forName: Notification.Name("com.borderline.app.setWindowOverride"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let userInfo = note.userInfo else { return }
            let widVal: CGWindowID? = {
                if let num = userInfo["wid"] as? NSNumber { return num.uint32Value }
                if let str = userInfo["wid"] as? String { return UInt32(str) }
                return nil
            }()
            guard let wid = widVal, let color = userInfo["color"] as? String else { return }
            Task { @MainActor [weak self] in
                if color == "none" || color.isEmpty {
                    self?.windowOverrides.removeValue(forKey: wid)
                } else if BorderColor.byID(color) != nil {
                    self?.windowOverrides[wid] = .color(color)
                }
            }
        }
        distributedObservers.append(setToken)

        let clearToken = dnc.addObserver(
            forName: Notification.Name("com.borderline.app.clearWindowOverrides"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clearAllWindowOverrides()
            }
        }
        distributedObservers.append(clearToken)
    }

    /// Maintains per-PID AXObservers for apps with styled windows so switching
    /// between windows of the same app (e.g. Opt-Tab / Cmd+` in Chrome) updates
    /// border z-order immediately without waiting for the reconcile timer.
    private func syncAXObservers(for pids: Set<pid_t>) {
        guard AXIsProcessTrusted() else {
            removeAllAXObservers()
            return
        }

        // Remove observers for apps that no longer have styled windows.
        for pid in Array(axObservers.keys) where !pids.contains(pid) {
            if let observer = axObservers.removeValue(forKey: pid) {
                CFRunLoopRemoveSource(
                    CFRunLoopGetMain(),
                    AXObserverGetRunLoopSource(observer),
                    .commonModes
                )
            }
        }

        let notifications: [CFString] = [
            kAXFocusedWindowChangedNotification as CFString,
            kAXMainWindowChangedNotification as CFString,
            kAXWindowMiniaturizedNotification as CFString,
            kAXWindowDeminiaturizedNotification as CFString,
            kAXUIElementDestroyedNotification as CFString,
        ]

        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let engine = Unmanaged<BorderlineEngine>.fromOpaque(refcon).takeUnretainedValue()
            Task { @MainActor in
                engine.syncBordersNow()
            }
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        for pid in pids where axObservers[pid] == nil {
            var observer: AXObserver?
            guard AXObserverCreate(pid, callback, &observer) == .success, let observer else {
                continue
            }
            let appElement = AXUIElementCreateApplication(pid)
            for name in notifications {
                AXObserverAddNotification(observer, appElement, name, selfPtr)
            }
            CFRunLoopAddSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(observer),
                .commonModes
            )
            axObservers[pid] = observer
        }
    }

    private func removeAllAXObservers() {
        for observer in axObservers.values {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(observer),
                .commonModes
            )
        }
        axObservers.removeAll()
    }

    func syncBordersNow() {
        guard isEnabled && hasAnyActiveRules else {
            hideAllOverlays()
            if !shrunkWindows.isEmpty {
                let snapshot = inspector.captureOnScreenWindows(includeAXTitles: false)
                restoreUnstyledShrunkWindows(in: snapshot.windows, styledWIDs: [])
            }
            return
        }

        let snapshot = inspector.captureOnScreenWindows(includeAXTitles: false)
        applyOverlays(from: snapshot)
    }

    func restoreAllShrunkWindows() {
        guard !shrunkWindows.isEmpty else { return }
        let snapshot = inspector.captureOnScreenWindows(includeAXTitles: false)
        restoreUnstyledShrunkWindows(in: snapshot.windows, styledWIDs: [])
        // Also best-effort restore any shrunk windows not currently on this Space.
        for (wid, record) in shrunkWindows {
            inspector.setWindowFrame(pid: record.pid, wid: wid, cgFrame: record.originalQuartz)
        }
        shrunkWindows.removeAll()
        lastShrinkAttemptFrame.removeAll()
    }

    private func applyOverlays(from snapshot: WindowInspector.Snapshot) {
        if !isEnabled {
            hideAllOverlays()
            restoreUnstyledShrunkWindows(in: snapshot.windows, styledWIDs: [])
            return
        }

        if snapshot.isMissionControlActive {
            hideAllOverlays()
            return
        }

        var currentStyledWIDs = Set<CGWindowID>()
        var styledPIDs = Set<pid_t>()
        var fastEntries: [FastTrackState.Entry] = []
        let quietSync = !fastTrackState.isRecentlyMoving

        // Iterate back-to-front so relative window ordering stays consistent.
        for win in snapshot.windows.reversed() {
            guard let color = effectiveColor(for: win.wid, bundleID: win.bundleID) else {
                continue
            }

            styledPIDs.insert(win.pid)

            // Hide border while a window is 100% occluded by an opaque window in front of it.
            if win.isFullyOccluded {
                continue
            }

            currentStyledWIDs.insert(win.wid)
            let overlay = overlays[win.wid] ?? {
                let created = BorderOverlayWindow()
                overlays[win.wid] = created
                return created
            }()

            var targetQuartz = win.cgBounds
            let cocoaFrame = WindowInspector.quartzToCocoa(win.cgBounds)

            // If the window touches any edge of its screen's visible area, shrink the
            // window inward by `borderWidth` so the outer border sits flush with the edge.
            if let insetCocoa = shrinkToFitBorderIfNeeded(for: win, cocoaFrame: cocoaFrame) {
                targetQuartz = WindowInspector.cocoaToQuartz(insetCocoa)
            }

            let overlayWID = overlay.cgWindowID
            let currentZ = overlayWID != 0 ? snapshot.overlayZIndices[overlayWID] : nil
            let needsZOrder = (currentZ == nil) || (currentZ! != win.zIndex - 1)

            overlay.update(
                targetQuartzBounds: targetQuartz,
                color: color.nsColor,
                borderWidth: borderWidth,
                targetWID: win.wid,
                needsZOrderUpdate: needsZOrder,
                syncAppKitFrame: quietSync
            )

            if overlay.cgWindowID != 0 {
                fastEntries.append(
                    FastTrackState.Entry(
                        targetWID: win.wid,
                        overlayWID: overlay.cgWindowID,
                        lastOrigin: targetQuartz.origin,
                        lastSize: targetQuartz.size
                    )
                )
            }
        }

        visibleStyledWIDs = currentStyledWIDs
        fastTrackState.update(entries: fastEntries, borderWidth: borderWidth, enabled: isEnabled)
        syncAXObservers(for: styledPIDs)

        for (wid, overlay) in overlays where !currentStyledWIDs.contains(wid) {
            overlay.hideOverlay()
        }

        restoreUnstyledShrunkWindows(in: snapshot.windows, styledWIDs: currentStyledWIDs)
    }

    private func shrinkToFitBorderIfNeeded(for win: TrackedWindow, cocoaFrame: NSRect) -> NSRect? {
        // Don't fight the user while they are dragging or resizing with the mouse.
        guard NSEvent.pressedMouseButtons == 0 else { return nil }
        guard AXIsProcessTrusted() else { return nil }

        // If we previously shrank this window and it hasn't been manually moved/resized,
        // compute from its original unshrunk frame so border width changes (e.g. 4px -> 2px)
        // also expand the window back out cleanly.
        var baseCocoa = cocoaFrame
        var existingRecord = shrunkWindows[win.wid]
        if let record = existingRecord {
            if frameDelta(win.cgBounds, record.lastShrunkQuartz) <= 8.0 {
                baseCocoa = WindowInspector.quartzToCocoa(record.originalQuartz)
            } else {
                // User manually moved/resized the window; forget the old baseline.
                shrunkWindows.removeValue(forKey: win.wid)
                existingRecord = nil
            }
        }

        // Find the screen containing the largest portion of this window.
        let bestScreen = NSScreen.screens.max { a, b in
            let areaA = a.frame.intersection(baseCocoa)
            let areaB = b.frame.intersection(baseCocoa)
            return (areaA.width * areaA.height) < (areaB.width * areaB.height)
        }
        guard let screen = bestScreen else { return nil }

        let vf = screen.visibleFrame
        let bw = borderWidth

        let newMinX = max(baseCocoa.minX, vf.minX + bw)
        let newMaxX = min(baseCocoa.maxX, vf.maxX - bw)
        let newMinY = max(baseCocoa.minY, vf.minY + bw)
        let newMaxY = min(baseCocoa.maxY, vf.maxY - bw)

        let newWidth = newMaxX - newMinX
        let newHeight = newMaxY - newMinY
        guard newWidth >= 100, newHeight >= 100 else { return nil }

        let targetCocoa = NSRect(x: newMinX, y: newMinY, width: newWidth, height: newHeight)
        let delta = frameDelta(targetCocoa, cocoaFrame)

        guard delta >= 0.5 else {
            lastShrinkAttemptFrame.removeValue(forKey: win.wid)
            return nil
        }

        // Avoid repeatedly issuing AX calls if the app refused to resize from this exact frame.
        if let prev = lastShrinkAttemptFrame[win.wid], prev == win.cgBounds {
            return nil
        }

        lastShrinkAttemptFrame[win.wid] = win.cgBounds
        let targetQuartz = WindowInspector.cocoaToQuartz(targetCocoa)
        if inspector.setWindowFrame(pid: win.pid, wid: win.wid, cgFrame: targetQuartz) {
            let originalQuartz = existingRecord?.originalQuartz ?? win.cgBounds
            shrunkWindows[win.wid] = ShrunkWindowRecord(
                pid: win.pid,
                originalQuartz: originalQuartz,
                lastShrunkQuartz: targetQuartz
            )
            return targetCocoa
        }
        return nil
    }

    private func restoreUnstyledShrunkWindows(
        in onScreenWindows: [TrackedWindow],
        styledWIDs: Set<CGWindowID>
    ) {
        guard !shrunkWindows.isEmpty else { return }

        let byWID = Dictionary(uniqueKeysWithValues: onScreenWindows.map { ($0.wid, $0) })

        for (wid, record) in shrunkWindows where !styledWIDs.contains(wid) {
            guard let win = byWID[wid] else { continue }
            // Only restore if the window is still where we shrank it (not manually dragged away).
            if frameDelta(win.cgBounds, record.lastShrunkQuartz) <= 8.0 {
                inspector.setWindowFrame(pid: record.pid, wid: wid, cgFrame: record.originalQuartz)
            }
            shrunkWindows.removeValue(forKey: wid)
            lastShrinkAttemptFrame.removeValue(forKey: wid)
        }
    }

    private func frameDelta(_ a: CGRect, _ b: CGRect) -> CGFloat {
        abs(a.minX - b.minX)
            + abs(a.minY - b.minY)
            + abs(a.width - b.width)
            + abs(a.height - b.height)
    }

    private func hideAllOverlays() {
        visibleStyledWIDs.removeAll()
        fastTrackState.update(entries: [], borderWidth: borderWidth, enabled: false)
        removeAllAXObservers()
        for overlay in overlays.values {
            overlay.hideOverlay()
        }
    }
}
