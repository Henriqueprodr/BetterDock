//
//  NudgeWidgets.swift
//  Docky
//
//  Taps, context menus and per-tile settings for the Google-backed dock
//  widgets. The views live in Nudge/UI: Up Next reuses the built-in calendar
//  widget with a Google source, Tasks is GoogleTasksWidgetTileView.
//

import AppKit
import SwiftUI

enum NudgeWidgetActions {
    static func openNextEvent() {
        let bridge = NudgeBridge.shared
        guard bridge.isConnected else {
            SettingsNavigator.shared.requestPane(id: "nudge")
            return
        }
        if let event = bridge.nextEvent, let url = event.joinURL ?? event.sourceURL {
            NSWorkspace.shared.open(url)
        } else if let url = URL(string: "https://calendar.google.com") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openTasks() {
        guard NudgeBridge.shared.isConnected else {
            SettingsNavigator.shared.requestPane(id: "nudge")
            return
        }
        if let url = URL(string: "https://tasks.google.com") { NSWorkspace.shared.open(url) }
    }

    static func contextActions(for id: DockyWidgetID, widget: WidgetTile) -> [ContextAction] {
        let bridge = NudgeBridge.shared
        var actions: [ContextAction] = []
        if bridge.isConnected {
            actions.append(.action(String(localized: "Refresh")) { bridge.refresh() })
        } else {
            actions.append(.action(String(localized: "Connect Google…")) {
                SettingsNavigator.shared.requestPane(id: "nudge")
            })
        }
        switch id {
        case .nudgeAgenda:
            if let event = bridge.nextEvent, let join = event.joinURL {
                actions.append(.action(String(localized: "Join “\(event.title)”")) { NSWorkspace.shared.open(join) })
            }
            actions.append(.action(String(localized: "Open Google Calendar")) {
                if let url = URL(string: "https://calendar.google.com") { NSWorkspace.shared.open(url) }
            })
        case .nudgeTasks:
            let listID = widget.settings["taskListID"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
            if bridge.isConnected, let top = bridge.tasks(inList: listID).first {
                actions.append(.action(String(localized: "Complete “\(top.title)”")) { bridge.complete(top) })
            }
            let panel = NudgeTaskPanelController.shared
            actions.append(.action(panel.isVisible ? String(localized: "Hide Task Panel") : String(localized: "Show Task Panel")) {
                panel.isVisible ? panel.hide() : panel.show()
            })
            actions.append(.action(String(localized: "Open Google Tasks")) {
                if let url = URL(string: "https://tasks.google.com") { NSWorkspace.shared.open(url) }
            })
        default:
            break
        }
        actions.append(.divider)
        actions.append(.action(String(localized: "Nudge Settings…")) {
            SettingsNavigator.shared.requestPane(id: "nudge")
        })
        return actions
    }
}

/// Per-tile settings for the Tasks widget: which Google Tasks list to show.
struct NudgeTasksWidgetSettingsContent: View {
    let tileID: String
    private var bridge: NudgeBridge { .shared }

    var body: some View {
        if bridge.taskLists.isEmpty {
            Text(bridge.isConnected ? "No Google Tasks lists yet." : "Connect Google in Settings → Nudge to choose a list.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            ExternalWidgetSettingsForm(tileID: tileID, schema: [
                WidgetSettingsField(
                    id: "taskListID",
                    label: String(localized: "List"),
                    type: .select,
                    defaultValue: .string(""),
                    options: [.init(value: "", label: String(localized: "All lists"))]
                        + bridge.taskLists.map { .init(value: $0.id, label: $0.title) }
                ),
            ])
        }
    }
}

/// Per-tile settings for Up Next (Google): which Google calendars to show.
/// Uses the same `calendar.calendarIDs` key as the built-in calendar widget.
struct NudgeAgendaWidgetSettingsContent: View {
    let tileID: String

    @State private var included: Set<String> = []
    private var bridge: NudgeBridge { .shared }
    private let settingKey = "calendar.calendarIDs"

    private var choices: [CalendarDescriptor] {
        bridge.calendars.filter { bridge.selectedCalendarIDs.contains($0.id) }
    }

    var body: some View {
        Group {
            if choices.isEmpty {
                Text(bridge.isConnected
                    ? "No Google calendars are selected. Pick them in Settings → Nudge."
                    : "Connect Google in Settings → Nudge to choose calendars.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Show events from")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ForEach(choices) { calendar in
                        Toggle(isOn: binding(for: calendar.id)) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color(nsColor: NSColor.fromNudgeHex(calendar.backgroundColorHex) ?? .systemBlue))
                                    .frame(width: 10, height: 10)
                                Text(calendar.title).lineLimit(1).truncationMode(.tail)
                            }
                        }
                        .toggleStyle(.checkbox)
                    }

                    Text("All calendars are shown when none are selected.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }
            }
        }
        .onAppear(perform: load)
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { included.contains(id) },
            set: { isOn in
                if isOn { included.insert(id) } else { included.remove(id) }
                persist()
            }
        )
    }

    private func load() {
        let available = Set(choices.map(\.id))
        let stored = TileStore.shared.widgetSettings(tileID: tileID)?.stringList(settingKey) ?? []
        let selection = available.intersection(stored)
        included = selection.isEmpty ? available : selection
    }

    private func persist() {
        let available = Set(choices.map(\.id))
        if included.isEmpty || included == available {
            TileStore.shared.setWidgetSetting(tileID: tileID, key: settingKey, value: nil)
        } else {
            TileStore.shared.setWidgetSetting(tileID: tileID, key: settingKey, value: .stringList(Array(included)))
        }
    }
}
