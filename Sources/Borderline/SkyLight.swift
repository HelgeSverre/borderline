import CoreGraphics
import Darwin
import Foundation

/// Dynamically loads private SkyLight window-ordering and positioning symbols so
/// Borderline can track and move border overlays directly in WindowServer at display
/// refresh rate without requiring SIP to be disabled.
final class SkyLight {
    static let shared = SkyLight()

    private typealias MainConnectionIDFn = @convention(c) () -> Int32
    private typealias OrderWindowFn = @convention(c) (Int32, UInt32, Int32, UInt32) -> CGError
    private typealias GetWindowBoundsFn = @convention(c) (Int32, UInt32, UnsafeMutablePointer<CGRect>) -> CGError
    private typealias MoveWindowFn = @convention(c) (Int32, UInt32, UnsafePointer<CGPoint>) -> CGError

    private let handle: UnsafeMutableRawPointer?
    private let mainConnectionIDFn: MainConnectionIDFn?
    private let orderWindowFn: OrderWindowFn?
    private let getWindowBoundsFn: GetWindowBoundsFn?
    private let moveWindowFn: MoveWindowFn?

    /// Window ordering modes matching CGSWindowOrderingMode.
    enum OrderMode: Int32 {
        case above = 1
        case below = -1
        case out = 0
    }

    var isAvailable: Bool {
        mainConnectionIDFn != nil && orderWindowFn != nil
    }

    var hasFastMove: Bool {
        mainConnectionIDFn != nil && getWindowBoundsFn != nil && moveWindowFn != nil
    }

    var connectionID: Int32 {
        mainConnectionIDFn?() ?? 0
    }

    private init() {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        handle = dlopen(path, RTLD_LAZY)
        guard let handle else {
            mainConnectionIDFn = nil
            orderWindowFn = nil
            getWindowBoundsFn = nil
            moveWindowFn = nil
            return
        }

        mainConnectionIDFn = dlsym(handle, "SLSMainConnectionID").map {
            unsafeBitCast($0, to: MainConnectionIDFn.self)
        }
        orderWindowFn = dlsym(handle, "SLSOrderWindow").map {
            unsafeBitCast($0, to: OrderWindowFn.self)
        }
        getWindowBoundsFn = dlsym(handle, "SLSGetWindowBounds").map {
            unsafeBitCast($0, to: GetWindowBoundsFn.self)
        }
        moveWindowFn = dlsym(handle, "SLSMoveWindow").map {
            unsafeBitCast($0, to: MoveWindowFn.self)
        }
    }

    @discardableResult
    func orderWindow(_ wid: CGWindowID, mode: OrderMode, relativeTo targetWID: CGWindowID) -> Bool {
        guard let orderWindowFn, wid != 0 else { return false }
        let cid = connectionID
        guard cid != 0 else { return false }
        return orderWindowFn(cid, wid, mode.rawValue, targetWID) == .success
    }

    func windowBounds(for wid: CGWindowID) -> CGRect? {
        guard let getWindowBoundsFn, wid != 0 else { return nil }
        let cid = connectionID
        guard cid != 0 else { return nil }
        var rect = CGRect.zero
        guard getWindowBoundsFn(cid, wid, &rect) == .success else { return nil }
        return rect
    }

    @discardableResult
    func moveWindow(_ wid: CGWindowID, to quartzOrigin: CGPoint) -> Bool {
        guard let moveWindowFn, wid != 0 else { return false }
        let cid = connectionID
        guard cid != 0 else { return false }
        var origin = quartzOrigin
        return moveWindowFn(cid, wid, &origin) == .success
    }
}
