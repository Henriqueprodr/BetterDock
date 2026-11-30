//
//  NudgeBridge.swift
//  Docky
//
//  Docky's view of Nudge's functionality: Google sign-in, upcoming events,
//  tasks, and reminder alerts. Backed by the NudgeCore engine.
//

import AppKit
import Foundation
import Observation
import SwiftUI

nonisolated struct NudgeEventSummary: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date?
    let isAllDay: Bool
    let location: String?
    let joinURL: URL?
    let htmlURL: URL?
    let colorHex: String?

    var locationLine: String? {
        if joinURL != nil { return "Video call" }
        return location
    }

    func startsSoon(from now: Date) -> Bool {
        let interval = start.timeIntervalSince(now)
        return interval > -60 && interval < 10 * 60
    }

    func relativeStart(from now: Date) -> String {
        if isAllDay { return "Today" }
        let interval = start.timeIntervalSince(now)
        if interval <= 0 { return "Now" }
        if interval < 3600 { return "in \(Int((interval / 60).rounded(.up))) min" }
        let formatter = DateFormatter()
        formatter.dateStyle = Calendar.current.isDateInToday(start) ? .none : .short
        formatter.timeStyle = .short
        return formatter.string(from: start)
    }
}

nonisolated struct NudgeTaskSummary: Identifiable, Equatable, Sendable {
    enum Priority: String, Sendable { case high, medium, low, none }

    let id: String
    let listID: String
    let listTitle: String
    let title: String
    let due: Date?
    let priority: Priority
    let webURL: URL?

    var isOverdue: Bool {
        guard let due else { return false }
        return due < Calendar.current.startOfDay(for: Date())
    }

    var dueBadge: String? {
        guard let due else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(due) { return "Today" }
        if calendar.isDateInTomorrow(due) { return "Tmrw" }
        if isOverdue { return "Overdue" }
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter.string(from: due)
    }

    var priorityColor: Color {
        switch priority {
        case .high: .red
        case .medium: .orange
        case .low: .blue
        case .none: .white.opacity(0.7)
        }
    }
}

@Observable
final class NudgeBridge {
    static let shared = NudgeBridge()

    private(set) var isConnected = false
    private(set) var accountEmail: String?
    private(set) var nextEvent: NudgeEventSummary?
    private(set) var upcomingEvents: [NudgeEventSummary] = []
    private(set) var tasks: [NudgeTaskSummary] = []
    private(set) var statusMessage: String?
    private(set) var isSigningIn = false

    var engine: NudgeEngineAdapter?

    private init() {}

    func start() {
        let adapter = NudgeEngineAdapter(bridge: self)
        engine = adapter
        adapter.start()
    }

    func signIn() {
        isSigningIn = true
        engine?.signIn()
    }

    func signOut() {
        engine?.signOut()
    }

    func refresh() {
        engine?.refresh()
    }

    func complete(_ task: NudgeTaskSummary) {
        tasks.removeAll { $0.id == task.id }
        engine?.complete(taskID: task.id, listID: task.listID)
    }

    // Updated by the adapter.

    func update(connected: Bool, email: String?) {
        isConnected = connected
        accountEmail = email
        isSigningIn = false
    }

    func update(events: [NudgeEventSummary]) {
        let now = Date()
        upcomingEvents = events.sorted { $0.start < $1.start }
        nextEvent = upcomingEvents.first { ($0.end ?? $0.start.addingTimeInterval(1800)) > now && !$0.isAllDay }
            ?? upcomingEvents.first { Calendar.current.isDateInToday($0.start) }
    }

    func update(tasks: [NudgeTaskSummary]) {
        self.tasks = tasks
    }

    func update(status: String?) {
        statusMessage = status
        if status != nil { isSigningIn = false }
    }
}
