//
//  DockyWidgets.swift
//  Docky
//
//  Widgets added by this fork, behind one `WidgetKind.docky(_)` case so the
//  upstream widget switches only need a single extra branch each.
//

import AppKit
import SwiftUI

nonisolated enum DockyWidgetID: String, CaseIterable, Codable, Sendable {
    /// Mode switcher: active mode capsule, other modes, friction countdown.
    case modeSwitcher
    /// Focus session ring.
    case focusTimer
    /// A web app / URL tile with a favicon and globe badge.
    case webLink
    /// Nudge: next calendar event with countdown and join link.
    case nudgeAgenda
    /// Nudge: Google Tasks, complete / snooze from the dock.
    case nudgeTasks
    /// Notes: Apple Notes & Obsidian recent notes + new note.
    case notes
    /// World Clock: configurable timezones.
    case worldClock
    /// Quick Timer & Stopwatch.
    case quickTimer
    /// Recent Downloads monitor.
    case recentDownloads
    /// Git Repo Status.
    case gitStatus
    /// Apple Shortcuts runner.
    case shortcuts
    /// Multi-site Quick Links bar.
    case quickLinks

    /// Persisted in saved layouts and mode docks. The prefix is the bundle
    /// id from before the BetterDock rename, kept as-is so existing docks
    /// keep their widgets; it is an identifier, not a bundle lookup.
    var ownerBundleIdentifier: String { "\(Self.ownerIdentifierPrefix).\(rawValue)" }
    static let ownerIdentifierPrefix = AppIdentity.previousIdentities.last?.bundleIdentifier ?? AppIdentity.fallbackBundleIdentifier

    var title: String {
        switch self {
        case .modeSwitcher: String(localized: "Modes")
        case .focusTimer: String(localized: "Focus Timer")
        case .webLink: String(localized: "Web Link")
        case .nudgeAgenda: String(localized: "Up Next (Nudge)")
        case .nudgeTasks: String(localized: "Google Tasks")
        case .notes: String(localized: "Notes")
        case .worldClock: String(localized: "World Clock")
        case .quickTimer: String(localized: "Quick Timer")
        case .recentDownloads: String(localized: "Recent Downloads")
        case .gitStatus: String(localized: "Git Repo Status")
        case .shortcuts: String(localized: "Shortcuts")
        case .quickLinks: String(localized: "Quick Links")
        }
    }

    var subtitle: String {
        switch self {
        case .modeSwitcher: String(localized: "Switch between Writing, Building, Social and your other modes.")
        case .focusTimer: String(localized: "Start and track a focus session for the current mode.")
        case .webLink: String(localized: "Pin a website or web app to the dock.")
        case .nudgeAgenda: String(localized: "Your next Google Calendar event with a countdown and join link.")
        case .nudgeTasks: String(localized: "Google Tasks: complete, snooze and prioritize right from the dock.")
        case .notes: String(localized: "Recent notes and quick new note for Apple Notes or Obsidian.")
        case .worldClock: String(localized: "Live world clocks with UTC offsets and working-hour indicators.")
        case .quickTimer: String(localized: "Standalone quick countdown presets (5m/15m/25m) and stopwatch.")
        case .recentDownloads: String(localized: "Newest files in Downloads with quick open and Finder reveal.")
        case .gitStatus: String(localized: "Live branch, dirty file count, and recent commits for a repo.")
        case .shortcuts: String(localized: "Run your macOS Shortcuts directly from the dock.")
        case .quickLinks: String(localized: "Multi-site favicon launcher bar with customizable bookmarks.")
        }
    }

    var systemImage: String {
        switch self {
        case .modeSwitcher: "square.stack.3d.forward.dottedline.fill"
        case .focusTimer: "timer"
        case .webLink: "globe"
        case .nudgeAgenda: "calendar.badge.clock"
        case .nudgeTasks: "checklist.checked"
        case .notes: "note.text"
        case .worldClock: "globe.americas.fill"
        case .quickTimer: "stopwatch"
        case .recentDownloads: "arrow.down.circle.fill"
        case .gitStatus: "arrow.triangle.branch"
        case .shortcuts: "square.stack.3d.up.fill"
        case .quickLinks: "bookmark.fill"
        }
    }

    var defaultSpan: TileSpan {
        switch self {
        case .modeSwitcher: .four
        case .focusTimer, .webLink: .one
        case .nudgeAgenda, .nudgeTasks, .notes, .worldClock, .quickTimer, .recentDownloads, .gitStatus, .shortcuts, .quickLinks: .three
        }
    }

    var supportedSpans: [TileSpan] {
        switch self {
        case .modeSwitcher: [.two, .three, .four]
        case .focusTimer: [.one, .two]
        case .webLink: [.one]
        case .nudgeAgenda, .nudgeTasks, .notes, .worldClock, .quickTimer, .recentDownloads, .gitStatus, .shortcuts, .quickLinks:
            [.one, .two, .three, .four]
        }
    }

    var isExpandable: Bool {
        switch self {
        case .nudgeAgenda, .nudgeTasks, .notes, .worldClock, .quickTimer, .recentDownloads, .gitStatus, .shortcuts, .quickLinks:
            true
        default:
            false
        }
    }

    var hasSettings: Bool {
        switch self {
        case .webLink, .nudgeAgenda, .nudgeTasks, .notes, .worldClock, .gitStatus, .shortcuts, .quickLinks:
            true
        default:
            false
        }
    }

    var registration: WidgetRegistration {
        WidgetRegistration(
            kind: .docky(self),
            ownerBundleIdentifier: ownerBundleIdentifier,
            defaultSpan: defaultSpan,
            // Web links need a URL, so they're added from the context
            // menu ("Add Web Link…") rather than dragged from the palette.
            includesInPalette: self != .webLink,
            includesInSmartStack: self == .nudgeAgenda || self == .nudgeTasks || self == .notes || self == .worldClock || self == .quickTimer || self == .recentDownloads
        )
    }

    func makePinnedItem(settings: WidgetSettings? = nil) -> PinnedTileItem {
        var item = PinnedTileItem.widget(kind: .docky(self), ownerBundleIdentifier: ownerBundleIdentifier, span: defaultSpan)
        item.widgetSettings = settings
        return item
    }
}

enum DockyWidgets {
    static func handleTap(_ widget: WidgetTile) {
        guard case let .docky(id) = widget.kind else { return }
        switch id {
        case .modeSwitcher:
            break // the view handles taps on individual modes
        case .focusTimer:
            ModeStore.shared.toggleFocus()
        case .webLink:
            if let url = WebLinkWidget.url(from: widget.settings) {
                NSWorkspace.shared.open(url)
            }
        case .nudgeAgenda:
            NudgeWidgetActions.openNextEvent()
        case .nudgeTasks:
            NudgeWidgetActions.openTasks()
        case .notes:
            let provider = widget.settings["provider"]?.stringValue.flatMap(NotesProvider.init(rawValue:)) ?? .appleNotes
            NotesService.shared.openApp(provider: provider)
        case .worldClock:
            WorkspaceService.shared.activateOrOpen(bundleIdentifier: "com.apple.clock")
        case .quickTimer:
            QuickTimerService.shared.togglePlayPause()
        case .recentDownloads:
            if let newest = DownloadsMonitorService.shared.items.first {
                DownloadsMonitorService.shared.openItem(newest)
            } else {
                DownloadsMonitorService.shared.openFolder()
            }
        case .gitStatus:
            let path = widget.settings["repoPath"]?.stringValue ?? GitStatusService.defaultRepoPath()
            GitStatusService.shared.openInTerminal(path: path)
        case .shortcuts:
            let name = widget.settings["shortcutName"]?.stringValue ?? ShortcutsService.shared.shortcutNames.first ?? ""
            if !name.isEmpty {
                ShortcutsService.shared.run(name: name)
            } else {
                ShortcutsService.shared.openShortcutsApp()
            }
        case .quickLinks:
            if let first = QuickLinkItem.parse(widget.settings).first {
                NSWorkspace.shared.open(first.url)
            }
        }
    }

    /// Switch / focus / Claude, shared by the switcher's menu and the
    /// dock's divider menu.
    static func modeActions() -> [ContextAction] {
        let store = ModeStore.shared
        var actions: [ContextAction] = store.modes.enumerated().map { index, mode in
            let shortcut = index < 9 ? "  ⌃⌥\(index + 1)" : ""
            return .action(mode.name + shortcut, isOn: store.activeModeID == mode.id) {
                store.requestSwitch(to: mode.id, source: .user)
            }
        }
        actions.append(.divider)
        actions.append(.action(String(localized: "Show Adjacent Modes in Dock"), isOn: store.showsAdjacentModesInSwitcher) {
            store.showsAdjacentModesInSwitcher.toggle()
        })
        actions.append(.action(String(localized: "Focus Mode (Drift Alerts)"), isOn: store.isFocusModeEnabled) {
            store.isFocusModeEnabled.toggle()
        })
        if store.startsTimerOnModeClick || store.focusSession != nil {
            actions.append(.action(store.focusSession == nil
                ? String(localized: "Start Focus Session")
                : String(localized: "Stop Focus Session")) {
                store.toggleFocus()
            })
        }
        actions.append(.action(String(localized: "Ask Claude…")) {
            ModeCommandBar.shared.show()
        })
        actions.append(.action(String(localized: "Edit Modes…")) {
            SettingsNavigator.shared.requestPane(id: "aiModes")
        })
        return actions
    }

    static func contextActions(for id: DockyWidgetID, widget: WidgetTile) -> [ContextAction] {
        switch id {
        case .modeSwitcher:
            return modeActions()
        case .focusTimer:
            return [.action(ModeStore.shared.focusSession == nil
                ? String(localized: "Start Focus Session")
                : String(localized: "Stop Focus Session")) {
                ModeStore.shared.toggleFocus()
            }]
        case .webLink:
            guard let url = WebLinkWidget.url(from: widget.settings) else { return [] }
            return [
                .action(String(localized: "Open \(url.host ?? url.absoluteString)")) { NSWorkspace.shared.open(url) },
                .action(String(localized: "Copy Link")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                },
            ]
        case .nudgeAgenda, .nudgeTasks:
            return NudgeWidgetActions.contextActions(for: id, widget: widget)
        case .notes:
            let provider = widget.settings["provider"]?.stringValue.flatMap(NotesProvider.init(rawValue:)) ?? .appleNotes
            let vault = widget.settings["obsidianVault"]?.stringValue
            return [
                .action(String(localized: "New Note")) {
                    NotesService.shared.createNewNote(provider: provider, obsidianVaultName: vault)
                },
                .action(String(localized: "Open \(provider.title)")) {
                    NotesService.shared.openApp(provider: provider)
                },
                .action(String(localized: "Refresh Notes")) {
                    NotesService.shared.refresh()
                },
            ]
        case .worldClock:
            return [
                .action(String(localized: "Open Clock")) {
                    WorkspaceService.shared.activateOrOpen(bundleIdentifier: "com.apple.clock")
                },
            ]
        case .quickTimer:
            let svc = QuickTimerService.shared
            return [
                .action(svc.isRunning ? String(localized: "Pause") : String(localized: "Start")) {
                    svc.togglePlayPause()
                },
                .action(String(localized: "Reset")) {
                    svc.reset()
                },
                .divider,
                .action("5 min") { svc.startPreset(minutes: 5) },
                .action("15 min") { svc.startPreset(minutes: 15) },
                .action("25 min") { svc.startPreset(minutes: 25) },
            ]
        case .recentDownloads:
            return [
                .action(String(localized: "Open Downloads Folder")) {
                    DownloadsMonitorService.shared.openFolder()
                },
                .action(String(localized: "Refresh")) {
                    DownloadsMonitorService.shared.refresh()
                },
            ]
        case .gitStatus:
            let path = widget.settings["repoPath"]?.stringValue ?? GitStatusService.defaultRepoPath()
            return [
                .action(String(localized: "Open in Terminal")) {
                    GitStatusService.shared.openInTerminal(path: path)
                },
                .action(String(localized: "Open in Editor")) {
                    GitStatusService.shared.openInEditor(path: path)
                },
                .action(String(localized: "Refresh")) {
                    GitStatusService.shared.ensureFresh(for: path, force: true)
                },
            ]
        case .shortcuts:
            return [
                .action(String(localized: "Open Shortcuts App")) {
                    ShortcutsService.shared.openShortcutsApp()
                },
                .action(String(localized: "Refresh Shortcuts")) {
                    ShortcutsService.shared.ensureFreshShortcuts(force: true)
                },
            ]
        case .quickLinks:
            return QuickLinkItem.parse(widget.settings).map { link in
                .action(link.title) { NSWorkspace.shared.open(link.url) }
            }
        }
    }
}

struct DockyWidgetView: View {
    let id: DockyWidgetID
    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool
    var isExpanded: Bool = false
    var isExpandedPreviewOpen: Bool = false

    var body: some View {
        switch id {
        case .modeSwitcher:
            ModeSwitcherWidgetView(cornerRadius: cornerRadius, renderedSpan: renderedSpan)
        case .focusTimer:
            FocusTimerWidgetView(cornerRadius: cornerRadius, renderedSpan: renderedSpan)
        case .webLink:
            WebLinkWidgetView(settings: tile.settings, cornerRadius: cornerRadius)
        case .nudgeAgenda:
            CalendarWidgetTileView(
                tile: tile,
                cornerRadius: cornerRadius,
                renderedSpan: renderedSpan,
                isWithinStack: isWithinStack,
                isExpanded: isExpanded,
                isExpandedPreviewOpen: isExpandedPreviewOpen,
                source: .google
            )
        case .nudgeTasks:
            GoogleTasksWidgetTileView(
                tile: tile,
                cornerRadius: cornerRadius,
                renderedSpan: renderedSpan,
                isWithinStack: isWithinStack,
                isExpanded: isExpanded,
                isExpandedPreviewOpen: isExpandedPreviewOpen
            )
        case .notes:
            NotesWidgetTileView(
                tile: tile,
                cornerRadius: cornerRadius,
                renderedSpan: renderedSpan,
                isWithinStack: isWithinStack,
                isExpanded: isExpanded,
                isExpandedPreviewOpen: isExpandedPreviewOpen
            )
        case .worldClock:
            WorldClockWidgetTileView(
                tile: tile,
                cornerRadius: cornerRadius,
                renderedSpan: renderedSpan,
                isWithinStack: isWithinStack,
                isExpanded: isExpanded,
                isExpandedPreviewOpen: isExpandedPreviewOpen
            )
        case .quickTimer:
            QuickTimerWidgetTileView(
                tile: tile,
                cornerRadius: cornerRadius,
                renderedSpan: renderedSpan,
                isWithinStack: isWithinStack,
                isExpanded: isExpanded,
                isExpandedPreviewOpen: isExpandedPreviewOpen
            )
        case .recentDownloads:
            RecentDownloadsWidgetTileView(
                tile: tile,
                cornerRadius: cornerRadius,
                renderedSpan: renderedSpan,
                isWithinStack: isWithinStack,
                isExpanded: isExpanded,
                isExpandedPreviewOpen: isExpandedPreviewOpen
            )
        case .gitStatus:
            GitStatusWidgetTileView(
                tile: tile,
                cornerRadius: cornerRadius,
                renderedSpan: renderedSpan,
                isWithinStack: isWithinStack,
                isExpanded: isExpanded,
                isExpandedPreviewOpen: isExpandedPreviewOpen
            )
        case .shortcuts:
            ShortcutsWidgetTileView(
                tile: tile,
                cornerRadius: cornerRadius,
                renderedSpan: renderedSpan,
                isWithinStack: isWithinStack,
                isExpanded: isExpanded,
                isExpandedPreviewOpen: isExpandedPreviewOpen
            )
        case .quickLinks:
            QuickLinksWidgetTileView(
                tile: tile,
                cornerRadius: cornerRadius,
                renderedSpan: renderedSpan,
                isWithinStack: isWithinStack,
                isExpanded: isExpanded,
                isExpandedPreviewOpen: isExpandedPreviewOpen
            )
        }
    }
}

/// Settings sheet content for widgets that have per-instance settings.
struct DockyWidgetSettingsContent: View {
    let id: DockyWidgetID
    let tileID: String

    var body: some View {
        switch id {
        case .webLink:
            ExternalWidgetSettingsForm(tileID: tileID, schema: [
                WidgetSettingsField(id: "url", label: String(localized: "URL"), type: .text),
                WidgetSettingsField(id: "title", label: String(localized: "Title (optional)"), type: .text),
            ])
        case .nudgeAgenda:
            NudgeAgendaWidgetSettingsContent(tileID: tileID)
        case .nudgeTasks:
            NudgeTasksWidgetSettingsContent(tileID: tileID)
        case .notes:
            NotesWidgetSettingsContent(tileID: tileID)
        case .worldClock:
            WorldClockWidgetSettingsContent(tileID: tileID)
        case .gitStatus:
            GitStatusWidgetSettingsContent(tileID: tileID)
        case .shortcuts:
            ShortcutsWidgetSettingsContent(tileID: tileID)
        case .quickLinks:
            QuickLinksWidgetSettingsContent(tileID: tileID)
        default:
            EmptyView()
        }
    }
}
