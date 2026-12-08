//
//  Presenters.swift
//  Docky
//
//  Drift nudge ("Back to Writing?") and the held-notification digest shown
//  when you enter a mode that had notifications waiting.
//

import AppKit
import SwiftUI

enum DriftNudgePresenter {
    private static var panel: NSPanel?
    private static var hideTask: Task<Void, Never>?
    /// "5 more minutes" mutes nudges until this time.
    private static var snoozedUntil: Date?

    static func show(mode: FocusMode, verdict: ActivityVerdict?, snapshot: ActivitySnapshot?, hidesAppAfter: TimeInterval? = nil) {
        if let snoozedUntil, snoozedUntil > Date() { return }
        dismiss()
        let what = snapshot?.host ?? snapshot?.appName ?? "something else"
        let belongsTo = verdict?.modeID.flatMap { ModeStore.shared.mode(id: $0) }
        let distractingApp = NSWorkspace.shared.frontmostApplication

        let view = DriftNudgeView(
            mode: mode,
            what: what,
            belongsTo: belongsTo?.id == mode.id ? nil : belongsTo,
            countdown: hidesAppAfter,
            onBack: {
                distractingApp?.hide()
                if let first = mode.apps?.dock?.first(where: {
                    !$0.contains("://") && ModeStore.folderName(fromDockEntry: $0) == nil
                }) {
                    WorkspaceService.shared.activateOrOpen(bundleIdentifier: first)
                }
                ActivityEngine.shared.resetDrift()
                dismiss()
            },
            onSnooze: {
                snoozedUntil = Date().addingTimeInterval(5 * 60)
                ActivityEngine.shared.resetDrift()
                dismiss()
            },
            onSwitch: belongsTo.flatMap { target in
                target.id == mode.id ? nil : {
                    ModeStore.shared.requestSwitch(to: target.id, source: .user)
                    dismiss()
                }
            }
        )
        let panel = DockFloatingPanel(acceptsKey: false) { view }
        panel.presentAboveDock()
        self.panel = panel

        hideTask = Task {
            if let hidesAppAfter {
                try? await Task.sleep(for: .seconds(hidesAppAfter))
                guard !Task.isCancelled else { return }
                distractingApp?.hide()
                ActivityEngine.shared.resetDrift()
            } else {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
            }
            dismiss()
        }
    }

    static func dismiss() {
        hideTask?.cancel()
        hideTask = nil
        (panel as? DockFloatingPanel)?.dismissAnimated()
        panel = nil
    }
}

struct DriftNudgeView: View {
    let mode: FocusMode
    let what: String
    let belongsTo: FocusMode?
    let countdown: TimeInterval?
    let onBack: () -> Void
    let onSnooze: () -> Void
    let onSwitch: (() -> Void)?

    @State private var start = Date()

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: mode.resolvedSymbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color(hex: mode.color) ?? .accentColor))
            VStack(alignment: .leading, spacing: 4) {
                Text("Back to \(mode.name)?")
                    .font(.headline)
                Group {
                    if let countdown {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            let left = max(0, Int(countdown - context.date.timeIntervalSince(start)))
                            Text("\(what) hides in \(left)s.")
                        }
                    } else {
                        Text("You drifted to \(what).")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("Back to \(mode.name)", action: onBack)
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: mode.color) ?? .accentColor)
                    Button("5 more min", action: onSnooze)
                        .buttonStyle(.bordered)
                    if let onSwitch, let belongsTo {
                        Button("Switch to \(belongsTo.name)", action: onSwitch)
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
    }
}

enum HeldDigestPresenter {
    private static var panel: NSPanel?

    static func show(_ items: [HeldNotification]) {
        dismiss()
        let view = HeldDigestView(items: items.sorted { $0.date > $1.date }) { dismiss() }
        let panel = DockFloatingPanel(acceptsKey: false) { view }
        panel.presentAboveDock()
        self.panel = panel
        Task {
            try? await Task.sleep(for: .seconds(30))
            dismiss()
        }
    }

    static func dismiss() {
        (panel as? DockFloatingPanel)?.dismissAnimated()
        panel = nil
    }
}

struct HeldDigestView: View {
    let items: [HeldNotification]
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(items.count) held while you were focused")
                    .font(.headline)
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
            }
            ForEach(items.prefix(5)) { item in
                Button {
                    if let bundle = item.bundleIdentifier { WorkspaceService.shared.activateOrOpen(bundleIdentifier: bundle) }
                    onClose()
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        AppIconView(bundleIdentifier: item.bundleIdentifier).frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(item.sender ?? item.appName).fontWeight(.semibold)
                                if item.urgency == .timeSensitive {
                                    Text("✦ \(item.tag?.detail ?? "Time-sensitive")").foregroundStyle(.purple)
                                }
                            }
                            Text(item.body).lineLimit(2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if items.count > 5 {
                Text("+\(items.count - 5) more").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 380)
    }
}
