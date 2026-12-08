//
//  DockReminderPresenter.swift
//  Docky
//
//  Shows Nudge's alerts (Google Calendar reminders, task nags, "sign in
//  again") as a card anchored to the dock, the same family as the drift
//  nudge. One alert at a time; the queue lives in ReminderPresentationCoordinator.
//

import AppKit
import SwiftUI

final class DockReminderPresenter: ReminderSurface {
    private let store = ReminderOverlayStore()
    private var panel: DockFloatingPanel?
    private var timedExitTask: Task<Void, Never>?
    private var onDismiss: (@MainActor () -> Void)?
    private var isHovered = false

    var presentationDuration = ReminderPresentationDuration.defaultValue
    var persistsUntilAction = false
    var presentsOverFullScreenApplications = false {
        didSet { applyCollectionBehavior() }
    }
    var joinsAllSpaces = true {
        didSet { applyCollectionBehavior() }
    }

    var isVisible: Bool { panel != nil && store.reminder != nil }
    var presentedReminder: Reminder? { store.reminder }

    func present(
        _ reminder: Reminder,
        onDismiss: @escaping @MainActor () -> Void,
        onSnooze: @escaping @MainActor () -> Void,
        onOpen: @escaping @MainActor () -> Void,
        onJoin: @escaping @MainActor () -> Void,
        onAction: @escaping @MainActor (ReminderAction) -> Void,
        onPresentationResult: @escaping @MainActor (Bool) -> Void
    ) {
        tearDownPanel()
        self.onDismiss = onDismiss
        store.present(reminder)
        let token = store.presentationToken

        let view = ReminderCardView(
            store: store,
            onDismiss: onDismiss,
            onSnooze: onSnooze,
            onOpen: onOpen,
            onJoin: onJoin,
            onAction: onAction,
            onHover: { [weak self] hovering in self?.setHovered(hovering) }
        )
        let panel = DockFloatingPanel(acceptsKey: false) { view }
        self.panel = panel
        applyCollectionBehavior()
        panel.presentAboveDock()
        scheduleTimedExit()

        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, self.store.presentationToken == token else { return }
            onPresentationResult(panel?.isOnActiveSpace ?? false)
        }
    }

    func dismiss() {
        timedExitTask?.cancel()
        timedExitTask = nil
        panel?.dismissAnimated()
        panel = nil
        store.clear()
        onDismiss = nil
        isHovered = false
    }

    func beginAction() {
        timedExitTask?.cancel()
        timedExitTask = nil
        store.beginAction()
    }

    func endAction(errorMessage: String?) {
        store.endAction(errorMessage: errorMessage)
        panel?.refit()
    }

    private func tearDownPanel() {
        timedExitTask?.cancel()
        timedExitTask = nil
        panel?.orderOut(nil)
        panel = nil
        isHovered = false
    }

    /// Hovering the card holds it on screen; leaving restarts the full timer.
    private func setHovered(_ hovering: Bool) {
        isHovered = hovering
        if hovering {
            timedExitTask?.cancel()
            timedExitTask = nil
        } else if !store.isPerformingAction {
            scheduleTimedExit()
        }
    }

    private func scheduleTimedExit() {
        timedExitTask?.cancel()
        guard !persistsUntilAction, store.reminder?.actions.contains(.signIn) != true else { return }
        let duration = presentationDuration.timeInterval
        timedExitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, !Task.isCancelled, !self.isHovered, self.store.reminder != nil else { return }
            self.onDismiss?()
        }
    }

    private func applyCollectionBehavior() {
        guard let panel else { return }
        var behavior: NSWindow.CollectionBehavior = [.ignoresCycle, .transient]
        if joinsAllSpaces { behavior.insert(.canJoinAllSpaces) }
        if presentsOverFullScreenApplications { behavior.insert(.fullScreenAuxiliary) }
        panel.collectionBehavior = behavior
    }
}

struct ReminderCardView: View {
    let store: ReminderOverlayStore
    let onDismiss: @MainActor () -> Void
    let onSnooze: @MainActor () -> Void
    let onOpen: @MainActor () -> Void
    let onJoin: @MainActor () -> Void
    let onAction: @MainActor (ReminderAction) -> Void
    let onHover: (Bool) -> Void

    var body: some View {
        if let reminder = store.reminder, let strip = store.stripPresentation {
            content(reminder: reminder, strip: strip)
        }
    }

    private func content(reminder: Reminder, strip: ReminderStripPresentation) -> some View {
        let accent = Color(hex: strip.accentHex) ?? .accentColor
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol(for: reminder))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(accent))

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(strip.eyebrow)
                        .font(.caption2.weight(.semibold))
                        .tracking(0.5)
                        .foregroundStyle(.secondary)
                    Text("\(strip.timeText) · \(strip.dateText)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent)
                    Spacer(minLength: 8)
                    Button(action: onDismiss) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss")
                }
                Text(strip.title)
                    .font(.headline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let metadata = strip.metadata {
                    Text(metadata)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let error = store.actionErrorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                buttons(reminder: reminder, strip: strip, accent: accent)
                    .padding(.top, 4)
                    .disabled(store.isPerformingAction)
            }
        }
        .padding(16)
        .frame(width: 380, alignment: .leading)
        .onHover(perform: onHover)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strip.accessibilityLabel)
    }

    @ViewBuilder
    private func buttons(reminder: Reminder, strip: ReminderStripPresentation, accent: Color) -> some View {
        let promotesJoin = reminder.joinURL != nil
        HStack(spacing: 8) {
            if promotesJoin {
                Button("Join", action: onJoin)
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
            }
            ForEach(Array(strip.actions.enumerated()), id: \.element) { index, action in
                let prominent = !promotesJoin && index == 0 && action != .notToday
                Button(action.title) { onAction(action) }
                    .buttonStyle(ProminenceButtonStyle(prominent: prominent, tint: accent))
                    .accessibilityLabel(action.accessibilityLabel)
            }
            if strip.hasSource {
                Button("Open", action: onOpen)
                    .buttonStyle(.bordered)
            }
            if !reminder.actions.contains(.signIn) {
                Button(strip.snoozeTitle, action: onSnooze)
                    .buttonStyle(.bordered)
                    .accessibilityLabel(strip.snoozeAccessibilityLabel)
            }
            if store.isPerformingAction {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func symbol(for reminder: Reminder) -> String {
        if reminder.actions.contains(.signIn) { return "person.crop.circle.badge.exclamationmark" }
        switch reminder.occurrenceID.sourceKind {
        case .calendar: return reminder.joinURL != nil ? "video.fill" : "calendar"
        case .task: return "checklist"
        default: return reminder.taskContext != nil ? "checklist" : "bell.fill"
        }
    }
}

/// `.borderedProminent` tinted to the alert's accent, or plain `.bordered`.
private struct ProminenceButtonStyle: PrimitiveButtonStyle {
    let prominent: Bool
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        if prominent {
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                .buttonStyle(.borderedProminent)
                .tint(tint)
        } else {
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                .buttonStyle(.bordered)
        }
    }
}
