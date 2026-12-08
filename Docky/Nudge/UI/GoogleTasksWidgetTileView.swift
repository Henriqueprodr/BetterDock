//
//  GoogleTasksWidgetTileView.swift
//  Docky
//
//  Google Tasks in the dock, built like the Reminders widget: the top task
//  in the collapsed tile, the whole list (complete, prioritize, snooze, open)
//  when it expands on hover.
//

import AppKit
import SwiftUI

struct GoogleTasksWidgetTileView: View {
    @Environment(\.widgetTextScale) private var textScale
    @Environment(\.widgetExpansionActions) private var expansionActions

    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool
    var isExpanded: Bool = false
    var isExpandedPreviewOpen: Bool = false

    private var bridge: NudgeBridge { .shared }

    /// Per-tile list choice; nil shows every list.
    private var taskListID: String? {
        tile.settings["taskListID"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var tasks: [TaskItem] {
        bridge.tasks(inList: taskListID)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            GeometryReader { proxy in
                let layout = layout(in: proxy.size)
                let expandedLayout = NudgeTaskListMetrics(size: proxy.size, textScale: textScale)

                ZStack {
                    if !isExpanded {
                        WidgetCardSurface(cornerRadius: cornerRadius, isWithinStack: isWithinStack)
                    }

                    content(layout: layout, now: context.date)
                        .opacity(isExpandedPreviewOpen && isExpanded ? 0 : 1)

                    if isExpanded {
                        expandedContent(layout: expandedLayout, now: context.date)
                            .transition(
                                .opacity.animation(.easeInOut(duration: 0.22).delay(0.22))
                                    .combined(with: .scale).combined(with: .slide)
                            )
                    }
                }
                .animation(.easeInOut(duration: 0.22), value: isExpanded)
                .animation(.easeOut(duration: 0.12), value: isExpandedPreviewOpen)
            }
        }
        .opacity(isExpandedPreviewOpen && !isExpanded ? 0.5 : 1)
        .animation(.easeOut(duration: 0.12), value: isExpandedPreviewOpen)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    // MARK: Collapsed

    @ViewBuilder
    private func content(layout: LayoutMetrics, now: Date) -> some View {
        if !bridge.isConnected && tasks.isEmpty {
            GoogleConnectCTAView(
                symbol: "checklist",
                reason: "Show your Google Tasks.",
                renderedSpan: renderedSpan,
                isExpanded: false
            )
        } else if let task = tasks.first {
            switch renderedSpan {
            case .one:
                oneUp(task: task, layout: layout, now: now)
            case .two:
                twoUp(task: task, layout: layout, now: now)
            case .three, .four:
                threeUp(task: task, layout: layout, now: now)
            }
        } else {
            emptyState(layout: layout)
        }
    }

    private func oneUp(task: TaskItem, layout: LayoutMetrics, now: Date) -> some View {
        VStack(spacing: layout.stackSpacing) {
            Text("TASKS")
                .font(.system(size: layout.captionFontSize, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.60))

            Text("\(tasks.count)")
                .font(.system(size: layout.prominentFontSize, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.96))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            WidgetStatusDot(color: Color(nsColor: NudgeTaskStyle.accentColor(for: task, now: now)).opacity(0.95), size: 6)
        }
        .padding(layout.contentPadding / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func twoUp(task: TaskItem, layout: LayoutMetrics, now: Date) -> some View {
        HStack(spacing: layout.contentGap) {
            tasksBadge(size: layout.badgeSize)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    WidgetStatusDot(color: Color(nsColor: NudgeTaskStyle.accentColor(for: task, now: now)), size: 7)
                    Text(task.title)
                        .font(.system(size: layout.titleFontSize, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.96))
                        .lineLimit(1)
                }

                Text(NudgeTaskStyle.dueLine(for: task, now: now))
                    .font(.system(size: layout.detailFontSize, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(layout.contentPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func threeUp(task: TaskItem, layout: LayoutMetrics, now: Date) -> some View {
        HStack(spacing: layout.contentGap) {
            tasksBadge(size: layout.badgeSize)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    WidgetStatusDot(color: Color(nsColor: NudgeTaskStyle.accentColor(for: task, now: now)), size: 7)
                    Text(task.title)
                        .font(.system(size: layout.titleFontSize, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.96))
                        .lineLimit(1)
                }

                Text(detailLine(for: task, now: now))
                    .font(.system(size: layout.detailFontSize, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            WidgetTrailingCircleButton(
                systemName: bridge.isCompleting(task) ? "hourglass" : "checkmark",
                size: layout.actionButtonSize,
                helpText: "Complete top task"
            ) {
                bridge.complete(task)
            }
        }
        .padding(.horizontal, layout.contentPadding + 2)
        .padding(.vertical, layout.contentPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func tasksBadge(size: CGFloat) -> some View {
        WidgetInsetBadge(size: size) {
            VStack(spacing: 0) {
                Text("TASKS")
                    .font(.system(size: max(7, size * 0.21), weight: .bold))
                    .foregroundStyle(Color(red: 0.35, green: 0.64, blue: 0.98))
                    .tracking(0.3)
                Text("\(tasks.count)")
                    .font(.system(size: max(12, size * 0.44), weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.96))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }

    private func emptyState(layout: LayoutMetrics) -> some View {
        Group {
            if renderedSpan == .one {
                VStack(spacing: layout.stackSpacing) {
                    Image(systemName: "checklist.checked")
                        .font(.system(size: layout.emptyIconSize, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.9))
                    Text("0")
                        .font(.system(size: layout.detailFontSize, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
            } else {
                HStack(spacing: layout.contentGap) {
                    tasksBadge(size: layout.badgeSize)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("All Clear")
                            .font(.system(size: layout.titleFontSize, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.94))
                            .lineLimit(1)

                        Text("No open Google Tasks")
                            .font(.system(size: layout.detailFontSize, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, layout.contentPadding + 2)
                .padding(.vertical, layout.contentPadding)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func accent(task: TaskItem, layout: LayoutMetrics, now: Date) -> some View {
        RoundedRectangle(cornerRadius: layout.accentWidth / 2, style: .continuous)
            .fill(Color(nsColor: NudgeTaskStyle.accentColor(for: task, now: now)).opacity(0.96))
            .frame(width: layout.accentWidth)
    }

    private func detailLine(for task: TaskItem, now: Date) -> String {
        let due = NudgeTaskStyle.dueLine(for: task, now: now)
        guard taskListID == nil, bridge.taskLists.count > 1,
              let list = bridge.taskLists.first(where: { $0.id == task.taskListID }) else { return due }
        return "\(due) • \(list.title)"
    }

    private func backgroundTintColor(now: Date) -> NSColor {
        let tint = tasks.first.map { NudgeTaskStyle.accentColor(for: $0, now: now) } ?? .systemBlue
        return NSColor.windowBackgroundColor.blended(withFraction: 0.18, of: tint) ?? .windowBackgroundColor
    }

    // MARK: Expanded

    @ViewBuilder
    private func expandedContent(layout: NudgeTaskListMetrics, now: Date) -> some View {
        WidgetPopoverShell(title: "Google Tasks", cornerRadius: cornerRadius) {
            if !bridge.isConnected && tasks.isEmpty {
                GoogleConnectCTAView(
                    symbol: "checklist",
                    reason: "Show your Google Tasks.",
                    renderedSpan: renderedSpan,
                    isExpanded: true
                )
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center) {
                        Text(bridge.taskLists.first { $0.id == taskListID }?.title ?? "All Tasks")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.58))
                        Spacer(minLength: 0)
                        WidgetPopoverPillButton(title: "Lists...") {
                            expansionActions.onOpenSettings?()
                        }
                    }

                    NudgeTaskListView(
                        tasks: tasks,
                        title: bridge.taskLists.first { $0.id == taskListID }?.title ?? "Tasks",
                        showsListNames: taskListID == nil && bridge.taskLists.count > 1,
                        showsHeader: false,
                        layout: layout,
                        now: now
                    )
                }
            }
        }
    }

    private func layout(in size: CGSize) -> LayoutMetrics {
        let minSide = min(max(size.width, 1), max(size.height, 1))
        let contentPadding = min(minSide * 0.12, 10)
        return LayoutMetrics(
            contentPadding: contentPadding,
            contentGap: min(minSide * 0.14, 12),
            stackSpacing: min(minSide * 0.05, 5),
            badgeSize: min(max(minSide - contentPadding * 2, 28), 44),
            actionButtonSize: min(max(minSide * 0.56, 26), 36),
            accentWidth: min(minSide * 0.09, 10),
            captionFontSize: min(minSide * 0.1, 11) * textScale,
            titleFontSize: min(minSide * 0.22, renderedSpan == .one ? 13 : 15) * textScale,
            prominentFontSize: min(minSide * 0.27, 26) * textScale,
            detailFontSize: min(minSide * 0.18, 12.5) * textScale,
            emptyIconSize: min(minSide * 0.28, 28)
        )
    }
}

private struct LayoutMetrics {
    let contentPadding: CGFloat
    let contentGap: CGFloat
    let stackSpacing: CGFloat
    let badgeSize: CGFloat
    let actionButtonSize: CGFloat
    let accentWidth: CGFloat
    let captionFontSize: CGFloat
    let titleFontSize: CGFloat
    let prominentFontSize: CGFloat
    let detailFontSize: CGFloat
    let emptyIconSize: CGFloat
}

// MARK: - Shared task list (expanded widget and the task panel)

/// Sizes for the task list, scaled from the space it gets, like the
/// calendar widget's expanded agenda.
struct NudgeTaskListMetrics {
    let contentPadding: CGFloat
    let sectionSpacing: CGFloat
    let headerFontSize: CGFloat
    let rowSpacing: CGFloat
    let rowGap: CGFloat
    let rowVerticalPadding: CGFloat
    let rowHorizontalPadding: CGFloat
    let rowCornerRadius: CGFloat
    let titleFontSize: CGFloat
    let detailFontSize: CGFloat
    let accentWidth: CGFloat

    init(size: CGSize, textScale: CGFloat) {
        let minSide = min(max(size.width, 1), max(size.height, 1))
        contentPadding = min(max(minSide * 0.07, 12), 22)
        sectionSpacing = min(max(minSide * 0.04, 10), 18)
        headerFontSize = min(max(minSide * 0.06, 13), 18) * textScale
        rowSpacing = min(max(minSide * 0.018, 4), 8)
        rowGap = min(max(minSide * 0.022, 6), 10)
        rowVerticalPadding = min(max(minSide * 0.018, 5), 8)
        rowHorizontalPadding = min(max(minSide * 0.025, 7), 12)
        rowCornerRadius = min(max(minSide * 0.03, 8), 12)
        titleFontSize = min(max(minSide * 0.05, 11), 14) * textScale
        detailFontSize = min(max(minSide * 0.04, 9), 12) * textScale
        accentWidth = min(max(minSide * 0.012, 3), 5)
    }
}

struct NudgeTaskListView: View {
    let tasks: [TaskItem]
    let title: String
    let showsListNames: Bool
    var showsHeader: Bool = true
    let layout: NudgeTaskListMetrics
    let now: Date

    private var bridge: NudgeBridge { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: layout.sectionSpacing) {
            if showsHeader {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.system(size: layout.headerFontSize, weight: .semibold))
                        .foregroundStyle(Color.blue)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(footer)
                        .font(.system(size: layout.detailFontSize, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }
            }

            if let error = bridge.taskActionError {
                Text(error)
                    .font(.system(size: layout.detailFontSize, weight: .medium))
                    .foregroundStyle(Color.red)
                    .lineLimit(2)
            }

            if tasks.isEmpty {
                Spacer(minLength: 0)
                VStack(spacing: 6) {
                    Image(systemName: "checklist.checked")
                        .font(.system(size: layout.headerFontSize * 1.6, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.84))
                    Text("All Clear")
                        .font(.system(size: layout.titleFontSize, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.94))
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: layout.rowSpacing) {
                        ForEach(tasks) { task in
                            NudgeTaskRow(
                                task: task,
                                listTitle: showsListNames ? bridge.taskLists.first { $0.id == task.taskListID }?.title : nil,
                                layout: layout,
                                now: now
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var footer: String {
        guard let metadata = bridge.engine?.tasksSync.metadata else { return "" }
        return TaskPanelFooterPresentation(taskCount: tasks.count, metadata: metadata, now: now).summary
    }
}

struct NudgeTaskRow: View {
    let task: TaskItem
    let listTitle: String?
    let layout: NudgeTaskListMetrics
    let now: Date

    @State private var isHovered = false
    private var bridge: NudgeBridge { .shared }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            NudgeTaskCheckButton(task: task, size: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.95))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(detail)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if let badge = TaskDueBadge(dueDate: task.dueDate, now: now) {
                Text(badge.text)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(badge.kind == .late ? Color.red : Color.white.opacity(0.58))
            }
            if task.priority != .none {
                WidgetStatusDot(color: Color(nsColor: NudgeTaskStyle.accentColor(for: task, now: now)), size: 6)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(isHovered ? 0.08 : 0))
        )
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { bridge.open(task) }
        .contextMenu { NudgeTaskMenu(task: task) }
    }

    private var detail: String {
        let due = NudgeTaskStyle.dueLine(for: task, now: now)
        guard let listTitle else { return due }
        return "\(due) • \(listTitle)"
    }
}

/// The task actions Nudge's panel offered, as a context menu.
struct NudgeTaskMenu: View {
    let task: TaskItem
    private var bridge: NudgeBridge { .shared }

    var body: some View {
        Button("Complete") { bridge.complete(task) }
        Button("Open in Google Tasks") { bridge.open(task) }
        Divider()
        Menu("Priority") {
            ForEach(TaskPriority.allCases, id: \.self) { priority in
                Toggle(priority.displayName, isOn: Binding(
                    get: { task.priority == priority },
                    set: { if $0 { bridge.setPriority(priority, for: task) } }
                ))
            }
        }
        Menu("Snooze") {
            Button("1 Hour") { bridge.snooze(task, for: 60 * 60) }
            Button("Until Tomorrow") { bridge.snoozeUntilTomorrow(task) }
        }
        Menu("Time") {
            Button("Use 9:00 AM") { bridge.setTimeOverride(task, hour: 9, minute: 0) }
            Button("Use 12:00 PM") { bridge.setTimeOverride(task, hour: 12, minute: 0) }
            if task.localTimeOverride != nil {
                Divider()
                Button("Clear Local Time") { bridge.setTimeOverride(task, hour: nil, minute: nil) }
            }
        }
        Divider()
        Button("Copy Title") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(task.title, forType: .string)
        }
    }
}

struct NudgeTaskCheckButton: View {
    let task: TaskItem
    let size: CGFloat

    @State private var isHovered = false
    private var bridge: NudgeBridge { .shared }

    var body: some View {
        let completing = bridge.isCompleting(task)
        Button {
            bridge.complete(task)
        } label: {
            Image(systemName: completing || isHovered ? "checkmark.circle" : "circle")
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(Color(nsColor: NudgeTaskStyle.checkColor(for: task)).opacity(completing ? 0.5 : 0.9))
        }
        .buttonStyle(.plain)
        .disabled(completing)
        .onHover { isHovered = $0 }
        .help("Complete")
        .accessibilityLabel("Complete \(task.title)")
    }
}

enum NudgeTaskStyle {
    /// Priority colour when one is set, otherwise how due the task is.
    static func accentColor(for task: TaskItem, now: Date) -> NSColor {
        if task.priority != .none,
           let color = NSColor.fromNudgeHex(NudgeBridge.shared.priorityColorHex(for: task.priority)) {
            return color
        }
        switch TaskDueBadge(dueDate: task.dueDate, now: now)?.kind {
        case .late: return .systemRed
        case .today: return .systemOrange
        case .upcoming: return .systemYellow
        case nil: return task.dueDate == nil ? .secondaryLabelColor : .systemYellow
        }
    }

    static func checkColor(for task: TaskItem) -> NSColor {
        guard task.priority != .none,
              let color = NSColor.fromNudgeHex(NudgeBridge.shared.priorityColorHex(for: task.priority)) else {
            return .white
        }
        return color
    }

    static func dueLine(for task: TaskItem, now: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        guard let due = task.dueDate,
              let day = calendar.date(from: DateComponents(year: due.year, month: due.month, day: due.day)) else {
            return "No due date"
        }
        var time = ""
        if let override = task.localTimeOverride,
           let date = calendar.date(bySettingHour: override.hour, minute: override.minute, second: 0, of: day) {
            time = " " + date.formatted(date: .omitted, time: .shortened)
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: day).day ?? 0
        switch days {
        case ..<0:
            return "Overdue • " + day.formatted(.dateTime.month(.abbreviated).day())
        case 0:
            return "Today" + time
        case 1:
            return "Tomorrow" + time
        case 2..<7:
            return day.formatted(.dateTime.weekday(.abbreviated)) + time
        default:
            return day.formatted(.dateTime.month(.abbreviated).day()) + time
        }
    }
}
