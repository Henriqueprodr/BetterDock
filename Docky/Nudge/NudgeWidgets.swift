//
//  NudgeWidgets.swift
//  Docky
//
//  Dock widgets backed by NudgeCore (Google Calendar + Google Tasks, the
//  reminder scheduler and nag engine from the Nudge app). The data comes
//  from `NudgeBridge`, which owns the NudgeCore engine.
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
        if let event = bridge.nextEvent, let url = event.joinURL ?? event.htmlURL {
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

    static func contextActions(for id: DockyWidgetID) -> [ContextAction] {
        let bridge = NudgeBridge.shared
        var actions: [ContextAction] = []
        if bridge.isConnected {
            actions.append(.action(String(localized: "Refresh")) { bridge.refresh() })
        } else {
            actions.append(.action(String(localized: "Connect Google…")) {
                SettingsNavigator.shared.requestPane(id: "nudge")
            })
        }
        if id == .nudgeTasks, bridge.isConnected {
            for task in bridge.tasks.prefix(5) {
                actions.append(.action(String(localized: "Complete “\(task.title)”")) { bridge.complete(task) })
            }
        }
        actions.append(.action(String(localized: "Nudge Settings…")) {
            SettingsNavigator.shared.requestPane(id: "nudge")
        })
        return actions
    }
}

struct NudgeAgendaWidgetView: View {
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan

    @Bindable private var bridge = NudgeBridge.shared

    var body: some View {
        WidgetCard(cornerRadius: cornerRadius) {
            if !bridge.isConnected {
                ConnectPrompt(symbol: "calendar.badge.clock", text: "Connect Google Calendar")
            } else if let event = bridge.nextEvent {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle().fill(Color(hex: event.colorHex) ?? .blue).frame(width: 6, height: 6)
                            Text(event.relativeStart(from: context.date))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(event.startsSoon(from: context.date) ? .orange : .white.opacity(0.7))
                        }
                        Text(event.title)
                            .font(.system(size: renderedSpan == .two ? 11 : 13, weight: .semibold))
                            .lineLimit(renderedSpan == .two ? 2 : 1)
                        if renderedSpan != .two, let location = event.locationLine {
                            Text(location).font(.system(size: 10)).opacity(0.65).lineLimit(1)
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ConnectPrompt(symbol: "checkmark.circle", text: "Nothing else today")
            }
        }
    }
}

struct NudgeTasksWidgetView: View {
    let settings: WidgetSettings
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan

    @Bindable private var bridge = NudgeBridge.shared

    private var maxItems: Int {
        let configured = Int(settings["maxItems"]?.doubleValue ?? 3)
        return renderedSpan == .two ? min(configured, 2) : configured
    }

    var body: some View {
        WidgetCard(cornerRadius: cornerRadius) {
            if !bridge.isConnected {
                ConnectPrompt(symbol: "checklist", text: "Connect Google Tasks")
            } else {
                let list = settings["list"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
                let tasks = bridge.tasks.filter { list == nil || $0.listTitle == list }.prefix(maxItems)
                if tasks.isEmpty {
                    ConnectPrompt(symbol: "checkmark.circle.fill", text: "All done")
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(tasks)) { task in
                            HStack(spacing: 6) {
                                Button {
                                    bridge.complete(task)
                                } label: {
                                    Image(systemName: "circle")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(task.priorityColor)
                                }
                                .buttonStyle(.plain)
                                Text(task.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                if let due = task.dueBadge {
                                    Text(due).font(.system(size: 9, weight: .semibold)).foregroundStyle(task.isOverdue ? .red : .white.opacity(0.6))
                                }
                            }
                            .foregroundStyle(.white)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct WidgetCard<Content: View>: View {
    let cornerRadius: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(.white.opacity(0.1)))
    }
}

private struct ConnectPrompt: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(text).lineLimit(2)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.white.opacity(0.75))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
