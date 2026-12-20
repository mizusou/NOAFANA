import AppKit
import CoreGraphics
import Foundation

@MainActor
public final class FullscreenMonitor {
    public var onFullscreenScreensChanged: ((Set<CGDirectDisplayID>) -> Void)?

    private var observers: [NSObjectProtocol] = []
    private var debounceTask: Task<Void, Never>?
    private var isStarted = false
    private(set) var fullscreenDisplayIDs: Set<CGDirectDisplayID> = []

    public init() {}

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        let wsCenter = NSWorkspace.shared.notificationCenter
        let events: [Notification.Name] = [
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didActivateApplicationNotification
        ]

        for name in events {
            let token = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.evaluateWithDebounce()
                }
            }
            observers.append(token)
        }

        let screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateWithDebounce()
            }
        }
        observers.append(screenToken)

        evaluate()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        debounceTask?.cancel()
        debounceTask = nil
        for token in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        observers.removeAll()
    }

    private func evaluateWithDebounce() {
        // Space transitions settle ~200-600ms after the notification.
        debounceTask?.cancel()
        evaluate()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.evaluate()
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.evaluate()
        }
    }

    public func evaluate() {
        let newSet = detectFullscreenDisplays()
        if newSet != fullscreenDisplayIDs {
            fullscreenDisplayIDs = newSet
            onFullscreenScreensChanged?(newSet)
        }
    }

    private func detectFullscreenDisplays() -> Set<CGDirectDisplayID> {
        var result = detectFullscreenSpaces()
        let screens = NSScreen.screens
        if !screens.isEmpty && result.count >= screens.count {
            return result
        }

        // Fallback for borderless fullscreen windows (e.g., games) running inside a normal Space.
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return result
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier

        for screen in screens {
            guard let displayID = screen.displayID, !result.contains(displayID) else { continue }
            // CGWindowList bounds use top-left origin across the primary display coordinate space.
            let screenRect = screenBoundsInQuartzCoordinates(for: screen)

            for info in windowList {
                guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                      pid != ownPID,
                      let layer = info[kCGWindowLayer as String] as? Int,
                      layer == 0,
                      let ownerName = info[kCGWindowOwnerName as String] as? String,
                      ownerName != "Finder",
                      ownerName != "Window Server",
                      ownerName != "Dock",
                      let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                      let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                    continue
                }

                // Exact full screen.frame match avoids false positives on maximized windows below the menu bar.
                let coversWidth = abs(bounds.width - screenRect.width) <= 2
                let coversHeight = abs(bounds.height - screenRect.height) <= 2
                let matchesOrigin = abs(bounds.minX - screenRect.minX) <= 2 && abs(bounds.minY - screenRect.minY) <= 2
                if coversWidth && coversHeight && matchesOrigin {
                    result.insert(displayID)
                    break
                }
            }
        }

        return result
    }

    private typealias MainConnFn = @convention(c) () -> Int32
    private typealias CopySpacesFn = @convention(c) (Int32) -> CFArray?

    private static let cgsFunctions: (mainConn: MainConnFn, copySpaces: CopySpacesFn)? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let connSym = dlsym(handle, "CGSMainConnectionID"),
              let copySym = dlsym(handle, "CGSCopyManagedDisplaySpaces") else {
            return nil
        }
        return (
            unsafeBitCast(connSym, to: MainConnFn.self),
            unsafeBitCast(copySym, to: CopySpacesFn.self)
        )
    }()

    /// Queries WindowServer via `CGSCopyManagedDisplaySpaces` to accurately detect native macOS
    /// fullscreen Spaces (type == 4), including on hardware-notched displays where the fullscreen
    /// window sits below the notch safe area.
    private func detectFullscreenSpaces() -> Set<CGDirectDisplayID> {
        guard let fns = Self.cgsFunctions,
              let displays = fns.copySpaces(fns.mainConn()) as? [[String: Any]] else {
            return []
        }

        // Map uppercase display UUID string -> CGDirectDisplayID.
        var uuidToDisplayID: [String: CGDirectDisplayID] = [:]
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
                  let uuidString = CFUUIDCreateString(nil, uuid) as String? else {
                continue
            }
            uuidToDisplayID[uuidString.uppercased()] = displayID
        }

        var result: Set<CGDirectDisplayID> = []
        let mainDisplayID = CGMainDisplayID()

        for entry in displays {
            guard let currentSpace = entry["Current Space"] as? [String: Any],
                  let spaceType = currentSpace["type"] as? Int,
                  spaceType == 4 else {
                continue
            }

            if displays.count == 1, uuidToDisplayID.count > 1 {
                // "Displays have separate Spaces" is off — all displays share the fullscreen Space.
                result.formUnion(uuidToDisplayID.values)
                continue
            }

            if let identifier = entry["Display Identifier"] as? String {
                if identifier == "Main" {
                    result.insert(mainDisplayID)
                } else if let displayID = uuidToDisplayID[identifier.uppercased()] {
                    result.insert(displayID)
                }
            }
        }

        return result
    }

    private func screenBoundsInQuartzCoordinates(for screen: NSScreen) -> CGRect {
        let primaryScreen = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first
        guard let primaryHeight = primaryScreen?.frame.height else {
            return screen.frame
        }
        let frame = screen.frame
        let quartzY = primaryHeight - frame.maxY
        return CGRect(x: frame.minX, y: quartzY, width: frame.width, height: frame.height)
    }
}

public extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    var isBuiltInDisplay: Bool {
        guard let displayID else { return false }
        return CGDisplayIsBuiltin(displayID) != 0
    }
}
