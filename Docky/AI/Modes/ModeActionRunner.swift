//
//  ModeActionRunner.swift
//  Docky
//
//  Runs a mode's onEnter / onExit actions: open or activate apps and URLs,
//  hide or quit apps, run a Shortcuts shortcut (the way to flip a system
//  Focus), run a shell command, or start a focus session.
//

import AppKit
import Foundation

enum ModeActionRunner {
    static func run(_ actions: [FocusMode.ModeAction], for mode: FocusMode) {
        for action in actions {
            if let target = action.open { open(target) }
            if let target = action.hide { hide(target, mode: mode) }
            if let target = action.quit { quit(target) }
            if let name = action.shortcut { runShortcut(name) }
            if let command = action.shell { runShell(command) }
            if let minutes = action.startFocusMinutes { ModeStore.shared.startFocus(minutes: minutes) }
        }
    }

    static func open(_ target: String) {
        if let url = URL(string: target), let scheme = url.scheme, !scheme.isEmpty, scheme != "web" {
            NSWorkspace.shared.open(url)
        } else if target.hasPrefix("web:"), let url = URL(string: "https://\(target.dropFirst(4))") {
            NSWorkspace.shared.open(url)
        } else {
            WorkspaceService.shared.activateOrOpen(bundleIdentifier: target)
        }
    }

    static func hide(_ target: String, mode: FocusMode) {
        let identifiers: [String]
        if target == "distracting" {
            identifiers = (mode.apps?.distracting ?? []).filter { !$0.hasPrefix("web:") }
        } else {
            identifiers = [target]
        }
        for identifier in identifiers {
            NSRunningApplication.runningApplications(withBundleIdentifier: identifier).forEach { $0.hide() }
        }
    }

    static func quit(_ target: String) {
        NSRunningApplication.runningApplications(withBundleIdentifier: target).forEach { $0.terminate() }
    }

    static func runShortcut(_ name: String) {
        launch("/usr/bin/shortcuts", ["run", name])
    }

    static func runShell(_ command: String) {
        launch("/bin/zsh", ["-lc", command])
    }

    private static func launch(_ executable: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}
