//
//  FullscreenSpaceProbe.swift
//  Docky
//
//  Synchronous "is the current Space on this display a fullscreen Space?"
//  check, read straight from SkyLight's managed-display-spaces table. Unlike
//  the window-list + AX heuristic in MainWindow, this is correct the moment
//  `activeSpaceDidChange` fires, before the fullscreen window has been laid
//  out or the WindowRegistry has rebuilt.
//

import AppKit
import CoreGraphics

enum FullscreenSpaceProbe {
    /// SkyLight space type for a fullscreen (or tiled-fullscreen) Space.
    /// 0 = user desktop, 2 = system (Dashboard), 4 = fullscreen.
    private static let fullscreenSpaceType = 4

    /// `true`/`false` when SkyLight answered for `screen`'s display, `nil`
    /// when the SPI is unavailable or the display couldn't be matched, in
    /// which case callers fall back to window-frame heuristics.
    static func currentSpaceIsFullscreen(on screen: NSScreen) -> Bool? {
        guard let display = managedDisplay(for: screen),
              let currentSpace = display["Current Space"] as? [String: Any],
              let type = (currentSpace["type"] as? NSNumber)?.intValue
        else {
            return nil
        }
        return type == fullscreenSpaceType
    }

    /// How many regular desktops (not fullscreen Spaces) `screen`'s display
    /// has, or nil when SkyLight doesn't answer.
    static func desktopCount(on screen: NSScreen) -> Int? {
        guard let spaces = managedDisplay(for: screen)?["Spaces"] as? [[String: Any]] else { return nil }
        return spaces.filter { ($0["type"] as? NSNumber)?.intValue == 0 }.count
    }

    private static func managedDisplay(for screen: NSScreen) -> [String: Any]? {
        guard let unmanaged = CGSCopyManagedDisplaySpaces(CGSMainConnectionID()) else { return nil }
        guard let displays = unmanaged.takeRetainedValue() as? [[String: Any]], !displays.isEmpty else {
            return nil
        }

        let identifier = displayUUIDString(for: screen)
        // With "Displays have separate Spaces" off there is a single entry
        // named "Main" that covers every display.
        return displays.first { ($0["Display Identifier"] as? String) == identifier }
            ?? (displays.count == 1 ? displays.first : nil)
            ?? displays.first { ($0["Display Identifier"] as? String) == "Main" }
    }

    private static func displayUUIDString(for screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
        else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
