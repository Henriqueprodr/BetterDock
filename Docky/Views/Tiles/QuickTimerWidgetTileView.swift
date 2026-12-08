//
//  QuickTimerWidgetTileView.swift
//  Docky
//
//  Quick countdown timer & stopwatch widget in Pic #1 & #2 styling.
//

import SwiftUI

struct QuickTimerWidgetTileView: View {
    @Environment(\.widgetTextScale) private var textScale
    @Environment(\.widgetExpansionActions) private var expansionActions

    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool
    var isExpanded: Bool = false
    var isExpandedPreviewOpen: Bool = false

    @ObservedObject private var service = QuickTimerService.shared

    private let presets = [5, 10, 15, 25, 45]

    var body: some View {
        TimelineView(.periodic(from: .now, by: service.isRunning ? 0.5 : 60)) { context in
            GeometryReader { proxy in
                let layout = layout(in: proxy.size)

                ZStack {
                    if !isExpanded {
                        WidgetCardSurface(cornerRadius: cornerRadius, isWithinStack: isWithinStack)
                    }

                    collapsedContent(layout: layout, now: context.date)
                        .opacity(isExpandedPreviewOpen && isExpanded ? 0 : 1)

                    if isExpanded {
                        expandedContent(now: context.date)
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
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    @ViewBuilder
    private func collapsedContent(layout: Metrics, now: Date) -> some View {
        let timeStr = displayedTime(at: now)
        let dotColor: Color = service.isFinished ? .green : (service.isRunning ? .orange : .gray)

        switch renderedSpan {
        case .one:
            VStack(spacing: 2) {
                Image(systemName: service.mode == .timer ? "timer" : "stopwatch")
                    .font(.system(size: max(12, layout.detailFontSize), weight: .semibold))
                    .foregroundStyle(dotColor)
                Text(timeStr)
                    .font(.system(size: layout.titleFontSize, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.95))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(layout.contentPadding / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .two:
            HStack(spacing: layout.contentGap) {
                timerBadge(size: layout.badgeSize, now: now, dotColor: dotColor)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: dotColor, size: 7)
                        Text(timeStr)
                            .font(.system(size: layout.titleFontSize, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                    }
                    Text(statusSubtitle)
                        .font(.system(size: layout.detailFontSize, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(layout.contentPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

        case .three, .four:
            HStack(spacing: layout.contentGap) {
                timerBadge(size: layout.badgeSize, now: now, dotColor: dotColor)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: dotColor, size: 7)
                        Text(timeStr)
                            .font(.system(size: layout.titleFontSize, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                    }
                    Text(statusSubtitle)
                        .font(.system(size: layout.detailFontSize, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                WidgetTrailingCircleButton(
                    systemName: service.isRunning ? "pause.fill" : "play.fill",
                    size: layout.actionButtonSize,
                    helpText: service.isRunning ? "Pause" : "Start"
                ) {
                    service.togglePlayPause()
                }
            }
            .padding(.horizontal, layout.contentPadding + 2)
            .padding(.vertical, layout.contentPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func timerBadge(size: CGFloat, now: Date, dotColor: Color) -> some View {
        WidgetInsetBadge(size: size) {
            ZStack {
                if service.mode == .timer {
                    Circle()
                        .stroke(Color.white.opacity(0.14), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: max(0.02, 1 - service.progress(at: now)))
                        .stroke(dotColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: service.mode == .timer ? "timer" : "stopwatch")
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
            }
            .padding(size * 0.16)
        }
    }

    private func expandedContent(now: Date) -> some View {
        WidgetPopoverShell(title: "Timer", cornerRadius: cornerRadius, showsSettingsButton: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    WidgetPopoverPillButton(title: "Timer", systemImage: service.mode == .timer ? "checkmark" : nil) {
                        service.switchMode(.timer)
                    }
                    WidgetPopoverPillButton(title: "Stopwatch", systemImage: service.mode == .stopwatch ? "checkmark" : nil) {
                        service.switchMode(.stopwatch)
                    }
                    Spacer(minLength: 0)
                }

                Text(displayedTime(at: now))
                    .font(.system(size: 36, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.96))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 4)

                if service.mode == .timer {
                    HStack(spacing: 6) {
                        ForEach(presets, id: \.self) { mins in
                            WidgetPopoverPillButton(title: "\(mins)m") {
                                service.startPreset(minutes: mins)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }

                Spacer(minLength: 0)

                HStack(spacing: 10) {
                    WidgetPopoverPillButton(title: "Reset", systemImage: "arrow.counterclockwise") {
                        service.reset()
                    }
                    Spacer(minLength: 0)
                    WidgetPopoverPillButton(
                        title: service.isRunning ? "Pause" : "Start",
                        systemImage: service.isRunning ? "pause.fill" : "play.fill"
                    ) {
                        service.togglePlayPause()
                    }
                }
            }
        }
    }

    private func displayedTime(at date: Date) -> String {
        switch service.mode {
        case .timer:
            QuickTimerService.formatted(service.remaining(at: date))
        case .stopwatch:
            QuickTimerService.formatted(service.elapsedStopwatch(at: date))
        }
    }

    private var statusSubtitle: String {
        if service.isFinished { return "Time’s up" }
        if service.isRunning { return service.mode.title + " running" }
        return service.mode.title + " paused"
    }

    private func layout(in size: CGSize) -> Metrics {
        let minSide = min(max(size.width, 1), max(size.height, 1))
        let contentPadding = min(minSide * 0.12, 10)
        return Metrics(
            contentPadding: contentPadding,
            contentGap: min(minSide * 0.14, 12),
            badgeSize: min(max(minSide - contentPadding * 2, 28), 44),
            actionButtonSize: min(max(minSide * 0.56, 26), 36),
            titleFontSize: min(minSide * 0.24, renderedSpan == .one ? 13 : 16) * textScale,
            detailFontSize: min(minSide * 0.18, 12.5) * textScale
        )
    }

    private struct Metrics {
        let contentPadding: CGFloat
        let contentGap: CGFloat
        let badgeSize: CGFloat
        let actionButtonSize: CGFloat
        let titleFontSize: CGFloat
        let detailFontSize: CGFloat
    }
}
