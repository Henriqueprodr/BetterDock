import Foundation

/// The on-screen surface that shows one reminder at a time. Nudge used a top-of-screen strip;
/// Docky shows a card anchored to the dock (`DockReminderPresenter`).
@MainActor
protocol ReminderSurface: AnyObject {
    var isVisible: Bool { get }
    var presentedReminder: Reminder? { get }

    /// Shows `reminder`. `onPresentationResult` reports whether it actually reached the screen;
    /// `false` sends it to the notification fallback or back to the queue.
    func present(
        _ reminder: Reminder,
        onDismiss: @escaping @MainActor () -> Void,
        onSnooze: @escaping @MainActor () -> Void,
        onOpen: @escaping @MainActor () -> Void,
        onJoin: @escaping @MainActor () -> Void,
        onAction: @escaping @MainActor (ReminderAction) -> Void,
        onPresentationResult: @escaping @MainActor (Bool) -> Void
    )
    func dismiss()
    func beginAction()
    func endAction(errorMessage: String?)
}
