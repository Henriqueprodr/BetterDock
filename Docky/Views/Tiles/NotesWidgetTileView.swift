//
//  NotesWidgetTileView.swift
//  Docky
//
//  Notes widget supporting both Apple Notes and Obsidian.
//  Hovering opens a menu with recent notes and a "+ New Note" button.
//

import AppKit
import SwiftUI

struct NotesWidgetTileView: View {
    @Environment(\.widgetTextScale) private var textScale
    @Environment(\.widgetExpansionActions) private var expansionActions

    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool
    var isExpanded: Bool = false
    var isExpandedPreviewOpen: Bool = false

    @ObservedObject private var service = NotesService.shared

    private var provider: NotesProvider {
        tile.settings["provider"]?.stringValue.flatMap(NotesProvider.init(rawValue:)) ?? .appleNotes
    }

    private var obsidianVault: String? {
        tile.settings["obsidianVault"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var notes: [NoteSummary] {
        service.notes(for: provider, vaultName: obsidianVault)
    }

    private var accentColor: Color {
        let rgb = provider.accentColor
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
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
        .task {
            service.ensureFreshNotes()
        }
    }

    // MARK: Collapsed Tile

    @ViewBuilder
    private func collapsedContent(layout: Metrics) -> some View {
        switch renderedSpan {
        case .one:
            VStack(spacing: 4) {
                providerIcon(size: layout.badgeSize * 0.62)
                Text(provider == .appleNotes ? "Notes" : "Obsidian")
                    .font(.system(size: max(9, layout.detailFontSize * 0.85), weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .lineLimit(1)
            }
            .padding(layout.contentPadding / 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .two:
            HStack(spacing: layout.contentGap) {
                WidgetInsetBadge(size: layout.badgeSize) {
                    providerIcon(size: layout.badgeSize * 0.62)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: accentColor, size: 7)
                        Text(notes.first?.title ?? provider.title)
                            .font(.system(size: layout.titleFontSize, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                    }
                    Text(notes.first.map { subtitle(for: $0) } ?? "Hover for recent notes")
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
                WidgetInsetBadge(size: layout.badgeSize) {
                    providerIcon(size: layout.badgeSize * 0.62)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetStatusDot(color: accentColor, size: 7)
                        Text(notes.first?.title ?? provider.title)
                            .font(.system(size: layout.titleFontSize, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .lineLimit(1)
                    }
                    Text(notes.first.map { subtitle(for: $0) } ?? "Hover for recent notes")
                        .font(.system(size: layout.detailFontSize, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                WidgetTrailingCircleButton(
                    systemName: "note.text",
                    size: layout.actionButtonSize,
                    helpText: "Open \(provider.title)"
                ) {
                    service.openApp(provider: provider)
                }
            }
            .padding(.horizontal, layout.contentPadding + 2)
            .padding(.vertical, layout.contentPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func providerIcon(size: CGFloat) -> some View {
        let icon = IconCacheService.shared.icon(forBundleIdentifier: provider.bundleIdentifier)
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
    }

    // MARK: Hover Popover

    private var expandedContent: some View {
        WidgetPopoverShell(title: "Notes · \(provider.title)", cornerRadius: cornerRadius) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(provider == .obsidian ? (obsidianVault ?? service.defaultObsidianVault()?.name ?? "Obsidian") : "Recent Notes")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.58))
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    WidgetPopoverPillButton(title: "New Note", systemImage: "square.and.pencil") {
                        service.createNewNote(provider: provider, obsidianVaultName: obsidianVault)
                        expansionActions.onDismiss?()
                    }
                }

                if notes.isEmpty {
                    Spacer(minLength: 0)
                    VStack(spacing: 6) {
                        Image(systemName: "note.text")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.75))
                        Text(service.isLoading ? "Loading Notes…" : "No Recent Notes")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                        Text("Create a new note or switch between Apple Notes and Obsidian in settings.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(notes) { note in
                                NotePopoverRow(
                                    note: note,
                                    accentColor: accentColor,
                                    subtitle: subtitle(for: note)
                                ) {
                                    service.openNote(note)
                                    expansionActions.onDismiss?()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private func subtitle(for note: NoteSummary) -> String {
        let rel = RelativeDateTimeFormatter()
        rel.unitsStyle = .abbreviated
        let timeString = note.modifiedAt > Date(timeIntervalSince1970: 1000)
            ? rel.localizedString(for: note.modifiedAt, relativeTo: Date())
            : ""
        return timeString.isEmpty ? note.folder : "\(note.folder) · \(timeString)"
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

private struct NotePopoverRow: View {
    let note: NoteSummary
    let accentColor: Color
    let subtitle: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                WidgetStatusDot(color: accentColor, size: 7)
                    .padding(.top, 5)

                VStack(alignment: .leading, spacing: 2) {
                    Text(note.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.95))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.08 : 0))
            )
            .animation(.easeOut(duration: 0.12), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct NotesWidgetSettingsContent: View {
    let tileID: String
    @ObservedObject private var service = NotesService.shared
    @State private var provider: NotesProvider = .appleNotes
    @State private var selectedVault: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Notes App", selection: $provider) {
                ForEach(NotesProvider.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: provider) { newValue in
                TileStore.shared.setWidgetSetting(tileID: tileID, key: "provider", value: .string(newValue.rawValue))
                NotesService.shared.ensureFreshNotes(force: true)
            }

            if provider == .obsidian {
                if service.obsidianVaults.isEmpty {
                    Text("No Obsidian vaults detected in Application Support/obsidian.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Vault", selection: $selectedVault) {
                        Text("Active Vault (Auto)").tag("")
                        ForEach(service.obsidianVaults) { vault in
                            Text(vault.name).tag(vault.name)
                        }
                    }
                    .onChange(of: selectedVault) { newValue in
                        TileStore.shared.setWidgetSetting(
                            tileID: tileID,
                            key: "obsidianVault",
                            value: newValue.isEmpty ? nil : .string(newValue)
                        )
                    }
                }
            }
        }
        .onAppear {
            let stored = TileStore.shared.widgetSettings(tileID: tileID)
            provider = stored?["provider"]?.stringValue.flatMap(NotesProvider.init(rawValue:)) ?? .appleNotes
            selectedVault = stored?["obsidianVault"]?.stringValue ?? ""
            service.ensureFreshNotes()
        }
    }
}
