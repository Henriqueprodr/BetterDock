//
//  GitStatusWidgetTileView.swift
//  Docky
//
//  Live Git branch, dirty file count, and recent commits for a configured repo.
//

import AppKit
import SwiftUI

struct GitStatusWidgetTileView: View {
    @Environment(\.widgetTextScale) private var textScale
    @Environment(\.widgetExpansionActions) private var expansionActions

    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool
    var isExpanded: Bool = false
    var isExpandedPreviewOpen: Bool = false

    @ObservedObject private var service = GitStatusService.shared

    private var repoPath: String {
        let configured = tile.settings["repoPath"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (configured?.isEmpty == false ? configured! : GitStatusService.defaultRepoPath())
    }

    private var snapshot: GitRepoSnapshot? {
        service.snapshot(for: repoPath)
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
        .task(id: repoPath) {
            service.ensureFresh(for: repoPath)
        }
    }

    @ViewBuilder
    private func collapsedContent(layout: Metrics) -> some View {
        let dotColor: Color = snapshot?.errorMessage != nil ? .red : ((snapshot?.isClean ?? true) ? .green : .orange)
        switch renderedSpan {
        case .one:
            VStack(spacing: 3) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: max(14, layout.badgeSize * 0.44), weight: .semibold))
                    .foregroundStyle(dotColor)
                Text(snapshot?.branch ?? "git")
                    .font(.system(size: max(9, layout.detailFontSize * 0.85), weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(1)
            }
            .padding(layout.contentPadding / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .two:
            HStack(spacing: layout.contentGap) {
                branchBadge(size: layout.badgeSize, dotColor: dotColor)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: dotColor, size: 7)
                        Text(snapshot?.repoName ?? URL(fileURLWithPath: repoPath).lastPathComponent)
                            .font(.system(size: layout.titleFontSize, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                    }
                    Text(summaryLine)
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
                branchBadge(size: layout.badgeSize, dotColor: dotColor)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: dotColor, size: 7)
                        Text("\(snapshot?.repoName ?? URL(fileURLWithPath: repoPath).lastPathComponent) · \(snapshot?.branch ?? "—")")
                            .font(.system(size: layout.titleFontSize, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                    }
                    Text(summaryLine)
                        .font(.system(size: layout.detailFontSize, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                WidgetTrailingCircleButton(
                    systemName: "terminal.fill",
                    size: layout.actionButtonSize,
                    helpText: "Open in Terminal"
                ) {
                    service.openInTerminal(path: repoPath)
                }
            }
            .padding(.horizontal, layout.contentPadding + 2)
            .padding(.vertical, layout.contentPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func branchBadge(size: CGFloat, dotColor: Color) -> some View {
        WidgetInsetBadge(size: size) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(dotColor)
        }
    }

    private var summaryLine: String {
        guard let snapshot else { return "Checking repository…" }
        if let err = snapshot.errorMessage { return err }
        var parts: [String] = []
        parts.append(snapshot.changes.isEmpty ? "Clean" : "\(snapshot.changes.count) changed")
        if snapshot.ahead > 0 { parts.append("↑\(snapshot.ahead)") }
        if snapshot.behind > 0 { parts.append("↓\(snapshot.behind)") }
        return parts.joined(separator: " · ")
    }

    private var expandedContent: some View {
        WidgetPopoverShell(title: "Git · \(snapshot?.repoName ?? "Repo")", cornerRadius: cornerRadius) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(snapshot?.branch ?? "—")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.65))
                    Spacer(minLength: 0)
                    WidgetPopoverPillButton(title: "Terminal") {
                        service.openInTerminal(path: repoPath)
                        expansionActions.onDismiss?()
                    }
                    WidgetPopoverPillButton(title: "Editor") {
                        service.openInEditor(path: repoPath)
                        expansionActions.onDismiss?()
                    }
                }

                if let error = snapshot?.errorMessage {
                    Text(error)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.white.opacity(0.6))
                    WidgetPopoverPillButton(title: "Choose Repository…") {
                        expansionActions.onOpenSettings?()
                    }
                } else if let snapshot {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 12) {
                            if !snapshot.changes.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Changes (\(snapshot.changes.count))")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(0.55))
                                    ForEach(snapshot.changes.prefix(10)) { file in
                                        HStack(spacing: 8) {
                                            Text(file.status)
                                                .font(.system(size: 11, weight: .bold).monospaced())
                                                .foregroundStyle(Color.orange)
                                                .frame(width: 22, alignment: .leading)
                                            Text(file.path)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(Color.white.opacity(0.9))
                                                .lineLimit(1)
                                                .truncationMode(.head)
                                        }
                                    }
                                }
                            }

                            if !snapshot.commits.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Recent Commits")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color.white.opacity(0.55))
                                    ForEach(snapshot.commits) { commit in
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(commit.subject)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(Color.white.opacity(0.94))
                                                .lineLimit(1)
                                            Text("\(commit.hash) · \(commit.relativeDate)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(Color.white.opacity(0.5))
                                        }
                                    }
                                }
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

struct GitStatusWidgetSettingsContent: View {
    let tileID: String
    @State private var path: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Repository Folder")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                TextField("/path/to/repo", text: $path)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { save() }
                Button("Choose…") { pickFolder() }
            }
            Button("Save & Refresh") { save() }
                .buttonStyle(.borderedProminent)
        }
        .onAppear {
            path = TileStore.shared.widgetSettings(tileID: tileID)?["repoPath"]?.stringValue
                ?? GitStatusService.defaultRepoPath()
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
            save()
        }
    }

    private func save() {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        TileStore.shared.setWidgetSetting(
            tileID: tileID,
            key: "repoPath",
            value: trimmed.isEmpty ? nil : .string(trimmed)
        )
        GitStatusService.shared.ensureFresh(for: trimmed, force: true)
    }
}
