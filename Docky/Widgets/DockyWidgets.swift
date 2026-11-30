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

    var ownerBundleIdentifier: String { "com.local.Docky.\(rawValue)" }

    var title: String {
        switch self {
        case .modeSwitcher: String(localized: "Modes")
        case .focusTimer: String(localized: "Focus Timer")
        case .webLink: String(localized: "Web Link")
        case .nudgeAgenda: String(localized: "Up Next (Nudge)")
        case .nudgeTasks: String(localized: "Tasks (Nudge)")
        }
    }

    var subtitle: String {
        switch self {
        case .modeSwitcher: String(localized: "Switch between Writing, Building, Social and your other modes, with focus friction.")
        case .focusTimer: String(localized: "Start and track a focus session for the current mode.")
        case .webLink: String(localized: "Pin a website or web app to the dock.")
        case .nudgeAgenda: String(localized: "Your next Google Calendar event with a countdown and join link.")
        case .nudgeTasks: String(localized: "Google Tasks: complete, snooze and prioritize without leaving the dock.")
        }
    }

    var systemImage: String {
        switch self {
        case .modeSwitcher: "square.stack.3d.forward.dottedline.fill"
        case .focusTimer: "timer"
        case .webLink: "globe"
        case .nudgeAgenda: "calendar.badge.clock"
        case .nudgeTasks: "checklist.checked"
        }
    }

    var defaultSpan: TileSpan {
        switch self {
        case .modeSwitcher: .four
        case .focusTimer, .webLink: .one
        case .nudgeAgenda, .nudgeTasks: .three
        }
    }

    var supportedSpans: [TileSpan] {
        switch self {
        case .modeSwitcher: [.two, .three, .four]
        case .focusTimer: [.one, .two]
        case .webLink: [.one]
        case .nudgeAgenda, .nudgeTasks: [.two, .three, .four]
        }
    }

    var isExpandable: Bool {
        switch self {
        case .nudgeAgenda, .nudgeTasks: true
        default: false
        }
    }

    var hasSettings: Bool {
        switch self {
        case .webLink, .nudgeTasks: true
        default: false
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
            includesInSmartStack: self == .nudgeAgenda || self == .nudgeTasks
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
        }
    }

    /// Switch / leave / focus / Claude, shared by the switcher's menu and
    /// the dock's divider menu.
    static func modeActions() -> [ContextAction] {
        let store = ModeStore.shared
        var actions: [ContextAction] = store.modes.enumerated().map { index, mode in
            let shortcut = index < 9 ? "  ⌃⌥\(index + 1)" : ""
            return .action(mode.name + shortcut, isOn: store.activeModeID == mode.id) {
                store.requestSwitch(to: mode.id, source: .user)
            }
        }
        actions.append(.divider)
        actions.append(.action(String(localized: "Leave Modes") + "  ⌃⌥0") {
            store.requestSwitch(to: nil, source: .user)
        })
        actions.append(.action(store.focusSession == nil
            ? String(localized: "Start Focus Session")
            : String(localized: "Stop Focus Session")) {
            store.toggleFocus()
        })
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
            return NudgeWidgetActions.contextActions(for: id)
        }
    }
}

struct DockyWidgetView: View {
    let id: DockyWidgetID
    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool

    var body: some View {
        switch id {
        case .modeSwitcher:
            ModeSwitcherWidgetView(cornerRadius: cornerRadius, renderedSpan: renderedSpan)
        case .focusTimer:
            FocusTimerWidgetView(cornerRadius: cornerRadius, renderedSpan: renderedSpan)
        case .webLink:
            WebLinkWidgetView(settings: tile.settings, cornerRadius: cornerRadius)
        case .nudgeAgenda:
            NudgeAgendaWidgetView(cornerRadius: cornerRadius, renderedSpan: renderedSpan)
        case .nudgeTasks:
            NudgeTasksWidgetView(settings: tile.settings, cornerRadius: cornerRadius, renderedSpan: renderedSpan)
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
        case .nudgeTasks:
            ExternalWidgetSettingsForm(tileID: tileID, schema: [
                WidgetSettingsField(id: "maxItems", label: String(localized: "Tasks shown"), type: .number, defaultValue: .number(3)),
                WidgetSettingsField(id: "list", label: String(localized: "List (blank = all)"), type: .text),
            ])
        default:
            EmptyView()
        }
    }
}
