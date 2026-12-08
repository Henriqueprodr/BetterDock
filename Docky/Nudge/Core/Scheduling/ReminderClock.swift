import Foundation

protocol ReminderClock {
    var now: Date { get }
}

nonisolated struct SystemReminderClock: ReminderClock {
    var now: Date {
        Date()
    }
}
