import AppKit
import CoreGraphics

/// One on-screen window as the window server reports it.
struct WindowInfo: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let appName: String
    /// Empty when the window server gives none (untitled, or Screen Recording not granted).
    let title: String
    /// Global, top-left origin — the same space as Accessibility frames.
    let bounds: CGRect
    /// 0 = frontmost.
    let zIndex: Int
    /// Share of the window's area not hidden by windows in front of it, 0…1.
    let uncoveredShare: Double

    var part: WindowPart { WindowCatalog.part(forUncoveredShare: uncoveredShare) }
}

/// Lists the windows the switcher offers: normal app windows that are on screen, on any display.
/// Minimized windows and windows on other Spaces are not in the window server's on-screen list
/// and so are never listed.
enum WindowCatalog {
    static func part(forUncoveredShare share: Double) -> WindowPart {
        share >= WindowScoreConfig.visibleAreaThreshold ? .visible : .covered
    }

    /// IDs of every window that currently exists, on or off screen. Used only to tell a closed
    /// window from one that is merely not showing; these are never listed.
    static func existingWindowIDs() -> Set<CGWindowID> {
        let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
        guard let infoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return Set(infoList.compactMap { ($0[kCGWindowNumber as String] as? Int).map { CGWindowID($0) } })
    }

    /// On-screen windows, front to back.
    static func onScreenWindows() -> [WindowInfo] {
        let selfPID = pid_t(ProcessInfo.processInfo.processIdentifier)
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let infoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var windows: [WindowInfo] = []
        var covers: [CGRect] = []
        var appNames: [pid_t: String] = [:]
        for info in infoList {
            // Normal app windows sit on layer 0; the menu bar, Dock and overlays do not.
            guard ((info[kCGWindowLayer as String] as? Int) ?? 0) == 0,
                  ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0.01,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != selfPID,
                  let number = info[kCGWindowNumber as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any]
            else { continue }
            var bounds = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(boundsDict as CFDictionary, &bounds),
                  bounds.width >= 40, bounds.height >= 40 else { continue }

            let appName: String
            if let cached = appNames[pid] {
                appName = cached
            } else {
                appName = NSRunningApplication(processIdentifier: pid)?.localizedName
                    ?? (info[kCGWindowOwnerName as String] as? String) ?? ""
                appNames[pid] = appName
            }

            windows.append(WindowInfo(
                id: CGWindowID(number),
                pid: pid,
                appName: appName,
                title: (info[kCGWindowName as String] as? String) ?? "",
                bounds: bounds,
                zIndex: windows.count,
                uncoveredShare: Occlusion.uncoveredShare(of: bounds, covers: covers)
            ))
            covers.append(bounds)
        }
        return windows
    }
}
