//
//  ShortcutsWidgetTileView.swift
//  Docky
//
//  Run pinned or recent macOS Shortcuts right from the dock or hover menu.
//

import SwiftUI

struct ShortcutsWidgetTileView: View {
    @Environment(\.widgetTextScale) private var textScale
    @Environment(\.widgetExpansionActions) private var expansionActions

    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool
    var isExpanded: Bool = false
    var isExpandedPreviewOpen: Bool = false

    @ObservedObject private var service = ShortcutsService.shared

    private var pinnedName: String? {
        let val = tile.settings["shortcutName"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let val, !val.isEmpty { return val }
        return service.shortcutNames.first
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = layout(in: proxy.size)

            ZStack {
                if !isExpanded {
                    WidgetCardSurface(cornerRadius: cornerRadius, isWithinStack: isWithinStack)
                }

                collapsedContent(layout: layout)
                    .opacity(isExpandedPreviewOpen && isExpanded ? 0 : 1)

                if isExpanded {
                    expandedContent
                        .transition(
                            .opacity.animation(.easeInOut(duration: 0.22).delay(0.22))
                                .combined(with: .scale).combined(with: .slide)
                        )
                }
            }
            .animation(.easeInOut(duration: 0.22), value: isExpanded)
            .animation(.easeOut(duration: 0.12), value: isExpandedPreviewOpen)
        }
        .opacity(isExpandedPreviewOpen && !isExpanded ? 0.5 : 1)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onAppear {
            service.ensureFreshShortcuts()
        }
    }

    @ViewBuilder
    private func collapsedContent(layout: Metrics) -> some View {
        let name = pinnedName ?? "Shortcuts"
        let isRunning = service.runningShortcut != nil
        switch renderedSpan {
        case .one:
            VStack(spacing: 3) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: max(14, layout.badgeSize * 0.44), weight: .semibold))
                    .foregroundStyle(Color.pink)
                Text("Run")
                    .font(.system(size: max(9, layout.detailFontSize * 0.85), weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
            }
            .padding(layout.contentPadding / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .two:
            HStack(spacing: layout.contentGap) {
                shortcutBadge(size: layout.badgeSize)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: isRunning ? .orange : .pink, size: 7)
                        Text(name)
                            .font(.system(size: layout.titleFontSize, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                    }
                    Text(statusLine)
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
                shortcutBadge(size: layout.badgeSize)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: isRunning ? .orange : .pink, size: 7)
                        Text(name)
                            .font(.system(size: layout.titleFontSize, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                    }
                    Text(statusLine)
                        .font(.system(size: layout.detailFontSize, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if let target = pinnedName {
                    WidgetTrailingCircleButton(
                        systemName: isRunning ? "hourglass" : "play.fill",
                        size: layout.actionButtonSize,
                        helpText: "Run \(target)"
                    ) {
                        service.run(name: target)
                    }
                }
            }
            .padding(.horizontal, layout.contentPadding + 2)
            .padding(.vertical, layout.contentPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func shortcutBadge(size: CGFloat) -> some View {
        WidgetInsetBadge(size: size) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(Color.pink)
        }
    }

    private var statusLine: String {
        if let running = service.runningShortcut { return "Running \(running)…" }
        if let last = service.lastCompletedShortcut { return "Ran \(last)" }
        return service.shortcutNames.isEmpty ? "No shortcuts" : "\(service.shortcutNames.count) shortcuts"
    }

    private var expandedContent: some View {
        WidgetPopoverShell(title: "Shortcuts", cornerRadius: cornerRadius) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Your Shortcuts")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.58))
                    Spacer(minLength: 0)
                    WidgetPopoverPillButton(title: "Open App") {
                        service.openShortcutsApp()
                        expansionActions.onDismiss?()
                    }
                }

                if service.shortcutNames.isEmpty {
                    Spacer(minLength: 0)
                    Text(service.isLoading ? "Loading Shortcuts…" : "No Shortcuts found")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .frame(maxWidth: .infinity)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(service.shortcutNames, id: \.self) { name in
                                Button {
                                    service.run(name: name)
                                } label: {
                                    HStack(spacing: 10) {
                                        WidgetStatusDot(
                                            color: service.runningShortcut == name ? .orange : .pink,
                                            size: 7
                                        )
                                        Text(name)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(Color.white.opacity(0.95))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                        Image(systemName: service.runningShortcut == name ? "hourglass" : "play.fill")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(Color.white.opacity(0.65))
                                    }
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func layout(in size: CGSize) -> Metrics {
        let minSide = min(max(size.width, 1), max(size.height, 1))
        let contentPadding = min(minSide * 0.12, 10)
        return Metrics(
            contentPadding: contentPadding,
            contentGap: min(minSide * 0.14, 12),
            badgeSize: min(max(minSide - contentPadding * 2, 28), 44),
            actionButtonSize: min(max(minSide * 0.56, 26), 36),
            titleFontSize: min(minSide * 0.22, renderedSpan == .one ? 13 : 15) * textScale,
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

struct ShortcutsWidgetSettingsContent: View {
    let tileID: String
    @ObservedObject private var service = ShortcutsService.shared
    @State private var selectedName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Primary Shortcut", selection: $selectedName) {
                Text("First Available").tag("")
                ForEach(service.shortcutNames, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .onChange(of: selectedName) { newValue in
                TileStore.shared.setWidgetSetting(
                    tileID: tileID,
                    key: "shortcutName",
                    value: newValue.isEmpty ? nil : .string(newValue)
                )
            }
        }
        .onAppear {
            service.ensureFreshShortcuts(force: true)
            selectedName = TileStore.shared.widgetSettings(tileID: tileID)?["shortcutName"]?.stringValue ?? ""
        }
    }
}
