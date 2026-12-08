//
//  QuickLinksWidgetTileView.swift
//  Docky
//
//  Multi-site quick links bar with cached favicons and a hover/click popover.
//

import AppKit
import SwiftUI

struct QuickLinkItem: Identifiable, Equatable {
    let title: String
    let url: URL

    var id: String { url.absoluteString }
    var host: String { url.host?.replacingOccurrences(of: "www.", with: "") ?? url.absoluteString }

    static let defaults: [QuickLinkItem] = [
        QuickLinkItem(title: "GitHub", url: URL(string: "https://github.com")!),
        QuickLinkItem(title: "Gmail", url: URL(string: "https://mail.google.com")!),
        QuickLinkItem(title: "Docs", url: URL(string: "https://docs.google.com")!),
        QuickLinkItem(title: "Chat", url: URL(string: "https://claude.ai")!),
    ]

    static func parse(_ settings: WidgetSettings) -> [QuickLinkItem] {
        guard let entries = settings.stringList("links"), !entries.isEmpty else {
            return defaults
        }
        let parsed = entries.compactMap { entry -> QuickLinkItem? in
            let parts = entry.split(separator: "|", maxSplits: 1).map(String.init)
            var rawURL = (parts.count > 1 ? parts[1] : parts[0]).trimmingCharacters(in: .whitespaces)
            guard !rawURL.isEmpty else { return nil }
            if !rawURL.contains("://") { rawURL = "https://\(rawURL)" }
            guard let url = URL(string: rawURL) else { return nil }
            let title = parts.count > 1 && !parts[0].trimmingCharacters(in: .whitespaces).isEmpty
                ? parts[0].trimmingCharacters(in: .whitespaces)
                : (url.host?.replacingOccurrences(of: "www.", with: "") ?? rawURL)
            return QuickLinkItem(title: title, url: url)
        }
        return parsed.isEmpty ? defaults : parsed
    }
}

struct QuickLinksWidgetTileView: View {
    @Environment(\.widgetTextScale) private var textScale
    @Environment(\.widgetExpansionActions) private var expansionActions

    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool
    var isExpanded: Bool = false
    var isExpandedPreviewOpen: Bool = false

    private var links: [QuickLinkItem] {
        QuickLinkItem.parse(tile.settings)
    }

    private var inlineLimit: Int {
        switch renderedSpan {
        case .one: 1
        case .two: 2
        case .three: 3
        case .four: 4
        }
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
    }

    @ViewBuilder
    private func collapsedContent(layout: Metrics) -> some View {
        HStack(spacing: layout.gap) {
            ForEach(links.prefix(inlineLimit)) { link in
                QuickLinkBadgeButton(link: link, size: layout.badgeSize)
            }
        }
        .padding(.horizontal, layout.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private var expandedContent: some View {
        WidgetPopoverShell(title: "Quick Links", cornerRadius: cornerRadius) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("\(links.count) links")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.58))
                    Spacer(minLength: 0)
                    WidgetPopoverPillButton(title: "Edit Links…") {
                        expansionActions.onOpenSettings?()
                    }
                }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(links) { link in
                            Button {
                                NSWorkspace.shared.open(link.url)
                                expansionActions.onDismiss?()
                            } label: {
                                HStack(spacing: 10) {
                                    QuickLinkFavicon(host: link.host, size: 24)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(link.title)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(Color.white.opacity(0.95))
                                            .lineLimit(1)
                                        Text(link.host)
                                            .font(.system(size: 12))
                                            .foregroundStyle(Color.white.opacity(0.55))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 4)
                                .padding(.horizontal, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open") { NSWorkspace.shared.open(link.url) }
                                Button("Copy Link") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func layout(in size: CGSize) -> Metrics {
        let minSide = min(max(size.width, 1), max(size.height, 1))
        let padding = min(minSide * 0.12, 10)
        return Metrics(
            padding: padding,
            gap: min(minSide * 0.14, 10),
            badgeSize: min(max(minSide - padding * 2, 26), 40)
        )
    }

    private struct Metrics {
        let padding: CGFloat
        let gap: CGFloat
        let badgeSize: CGFloat
    }
}

private struct QuickLinkBadgeButton: View {
    let link: QuickLinkItem
    let size: CGFloat
    @State private var isHovered = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(link.url)
        } label: {
            WidgetInsetBadge(size: size) {
                QuickLinkFavicon(host: link.host, size: size * 0.56)
            }
            .scaleEffect(isHovered ? 1.06 : 1)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help("\(link.title) (\(link.host))")
    }
}

private struct QuickLinkFavicon: View {
    let host: String
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            } else {
                Text(String(host.prefix(1)).uppercased())
                    .font(.system(size: size * 0.65, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.9))
            }
        }
        .frame(width: size, height: size)
        .onAppear {
            FaviconCache.shared.image(for: host) { image = $0 }
        }
    }
}

struct QuickLinksWidgetSettingsContent: View {
    let tileID: String
    @State private var rawText: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Links (one per line: Title | https://example.com)")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $rawText)
                .font(.system(.caption, design: .monospaced))
                .frame(height: 120)
            Button("Save Links") {
                let lines = rawText
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                TileStore.shared.setWidgetSetting(
                    tileID: tileID,
                    key: "links",
                    value: lines.isEmpty ? nil : .stringList(lines)
                )
            }
            .buttonStyle(.borderedProminent)
        }
        .onAppear {
            let links = QuickLinkItem.parse(TileStore.shared.widgetSettings(tileID: tileID) ?? [:])
            rawText = links.map { "\($0.title) | \($0.url.absoluteString)" }.joined(separator: "\n")
        }
    }
}
