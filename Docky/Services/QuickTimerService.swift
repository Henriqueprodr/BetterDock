//
//  QuickTimerService.swift
//  Docky
//
//  Standalone countdown timer and stopwatch service for the Quick Timer widget,
//  independent from ModeStore's focus timer.
//

import AppKit
import Combine
import Foundation

@MainActor
final class QuickTimerService: ObservableObject {
    static let shared = QuickTimerService()

    enum Mode: String, CaseIterable, Identifiable {
        case timer
        case stopwatch

        var id: String { rawValue }
        var title: String {
            switch self {
            case .timer: "Timer"
            case .stopwatch: "Stopwatch"
            }
        }
    }

    @Published var mode: Mode = .timer
    @Published private(set) var isRunning = false
    @Published private(set) var isFinished = false
    @Published private(set) var targetDuration: TimeInterval = 15 * 60
    @Published private(set) var pausedRemaining: TimeInterval = 15 * 60
    @Published private(set) var stopwatchElapsed: TimeInterval = 0

    private var timerStartedAt: Date?
    private var timerEndsAt: Date?
    private var stopwatchStartedAt: Date?
    private var completionTask: Task<Void, Never>?

    private init() {}

    func remaining(at date: Date = Date()) -> TimeInterval {
        if isRunning, let timerEndsAt {
            return max(0, timerEndsAt.timeIntervalSince(date))
        }
        return max(0, pausedRemaining)
    }

    func elapsedStopwatch(at date: Date = Date()) -> TimeInterval {
        if isRunning, let stopwatchStartedAt {
            return stopwatchElapsed + max(0, date.timeIntervalSince(stopwatchStartedAt))
        }
        return stopwatchElapsed
    }

    func progress(at date: Date = Date()) -> Double {
        guard mode == .timer, targetDuration > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(at: date) / targetDuration))
    }

    func setPreset(minutes: Int) {
        mode = .timer
        stopInternal()
        isFinished = false
        targetDuration = TimeInterval(max(1, minutes) * 60)
        pausedRemaining = targetDuration
    }

    func startPreset(minutes: Int) {
        setPreset(minutes: minutes)
        start()
    }

    func switchMode(_ newMode: Mode) {
        guard mode != newMode else { return }
        pause()
        mode = newMode
        isFinished = false
    }

    func togglePlayPause() {
        isRunning ? pause() : start()
    }

    func start() {
        guard !isRunning else { return }
        isFinished = false
        let now = Date()
        switch mode {
        case .timer:
            if pausedRemaining <= 0 {
                pausedRemaining = targetDuration
            }
            let remaining = pausedRemaining
            timerStartedAt = now
            timerEndsAt = now.addingTimeInterval(remaining)
            isRunning = true
            scheduleCompletion(after: remaining)
        case .stopwatch:
            stopwatchStartedAt = now
            isRunning = true
        }
    }

    func pause() {
        guard isRunning else { return }
        let now = Date()
        switch mode {
        case .timer:
            pausedRemaining = remaining(at: now)
            timerStartedAt = nil
            timerEndsAt = nil
        case .stopwatch:
            stopwatchElapsed = elapsedStopwatch(at: now)
            stopwatchStartedAt = nil
        }
        completionTask?.cancel()
        completionTask = nil
        isRunning = false
    }

    func reset() {
        stopInternal()
        isFinished = false
        switch mode {
        case .timer:
            pausedRemaining = targetDuration
        case .stopwatch:
            stopwatchElapsed = 0
        }
    }

    private func stopInternal() {
        completionTask?.cancel()
        completionTask = nil
        timerStartedAt = nil
        timerEndsAt = nil
        stopwatchStartedAt = nil
        isRunning = false
    }

    private func scheduleCompletion(after seconds: TimeInterval) {
        completionTask?.cancel()
        completionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.05, seconds)))
            guard !Task.isCancelled, let self, self.isRunning, self.mode == .timer else { return }
            self.isRunning = false
            self.pausedRemaining = 0
            self.timerStartedAt = nil
            self.timerEndsAt = nil
            self.isFinished = true
            NSSound(named: "Glass")?.play()
        }
    }

    static func formatted(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
