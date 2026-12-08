//
//  RecentDownloadsWidgetTileView.swift
//  Docky
//
//  Shows the newest file in ~/Downloads on the dock tile and a hover/click
//  popover listing recent downloads in Pic #1 & #2 styling.
//

import AppKit
import SwiftUI

struct RecentDownloadsWidgetTileView: View {
    @Environment(\.widgetTextScale) private var textScale
    @Environment(\.widgetExpansionActions) private var expansionActions

    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool
    var isExpanded: Bool = false
    var isExpandedPreviewOpen: Bool = false

    @ObservedObject private var service = DownloadsMonitorService.shared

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
            service.startIfNeeded()
        }
    }

    @ViewBuilder
    private func collapsedContent(layout: Metrics) -> some View {
        let newest = service.items.first
        switch renderedSpan {
        case .one:
            VStack(spacing: 3) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: max(14, layout.badgeSize * 0.48), weight: .semibold))
                    .foregroundStyle(Color.cyan)
                Text("\(service.items.count)")
                    .font(.system(size: layout.detailFontSize, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.8))
            }
            .padding(layout.contentPadding / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .two:
            HStack(spacing: layout.contentGap) {
                leadingBadge(item: newest, size: layout.badgeSize)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: .cyan, size: 7)
                        Text(newest?.name ?? "Downloads")
                            .font(.system(size: layout.titleFontSize, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(newest.map { subtitle(for: $0) } ?? "Folder empty")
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
                leadingBadge(item: newest, size: layout.badgeSize)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: .cyan, size: 7)
                        Text(newest?.name ?? "Downloads")
                            .font(.system(size: layout.titleFontSize, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(newest.map { subtitle(for: $0) } ?? "No recent downloads")
                        .font(.system(size: layout.detailFontSize, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if let newest {
                    WidgetTrailingCircleButton(
                        systemName: "folder.fill",
                        size: layout.actionButtonSize,
                        helpText: "Reveal in Finder"
                    ) {
                        service.revealItem(newest)
                    }
                }
            }
            .padding(.horizontal, layout.contentPadding + 2)
            .padding(.vertical, layout.contentPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func leadingBadge(item: DownloadItem?, size: CGFloat) -> some View {
        WidgetInsetBadge(size: size) {
            if let item {
                Image(nsImage: IconCacheService.shared.icon(forFileURL: item.url))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size * 0.68, height: size * 0.68)
            } else {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(Color.cyan)
            }
        }
    }

    private var expandedContent: some View {
        WidgetPopoverShell(title: "Downloads", cornerRadius: cornerRadius, showsSettingsButton: false) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Recent")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.58))
                    Spacer(minLength: 0)
                    WidgetPopoverPillButton(title: "Open Folder") {
                        service.openFolder()
                        expansionActions.onDismiss?()
                    }
                }

                if service.items.isEmpty {
                    Spacer(minLength: 0)
                    Text("No files in ~/Downloads")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .frame(maxWidth: .infinity)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(service.items) { item in
                                DownloadRowView(item: item, subtitle: subtitle(for: item)) {
                                    service.openItem(item)
                                    expansionActions.onDismiss?()
                                } reveal: {
                                    service.revealItem(item)
                                    expansionActions.onDismiss?()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func subtitle(for item: DownloadItem) -> String {
        let rel = RelativeDateTimeFormatter()
        rel.unitsStyle = .abbreviated
        let timeStr = rel.localizedString(for: item.modifiedAt, relativeTo: Date())
        return item.isDirectory ? "Folder · \(timeStr)" : "\(item.formattedSize) · \(timeStr)"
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

private struct DownloadRowView: View {
    let item: DownloadItem
    let subtitle: String
    let open: () -> Void
    let reveal: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(nsImage: IconCacheService.shared.icon(forFileURL: item.url))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.95))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.08 : 0))
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Open", action: open)
            Button("Reveal in Finder", action: reveal)
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url.path, forType: .string)
            }
        }
    }
}
