//
//  WidgetDesignSystem.swift
//  Docky
//
//  Shared visual primitives for Docky widgets (tile cards and expanded
//  popovers): translucent dark-slate card, inset leading badge, rounded
//  category dot, circular trailing action button, and clean headered popover.
//

import AppKit
import SwiftUI

struct WidgetExpansionActions {
    var onDismiss: (() -> Void)?
    var onOpenSettings: (() -> Void)?
}

private struct WidgetExpansionActionsKey: EnvironmentKey {
    static let defaultValue = WidgetExpansionActions()
}

extension EnvironmentValues {
    var widgetExpansionActions: WidgetExpansionActions {
        get { self[WidgetExpansionActionsKey.self] }
        set { self[WidgetExpansionActionsKey.self] = newValue }
    }
}

/// Translucent dark-slate card fill shared by dock widget tiles.
struct WidgetCardSurface: View {
    let cornerRadius: CGFloat
    let isWithinStack: Bool
    var tint: Color? = nil
    var tintStrength: Double = 0.14

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            Color(red: 0.14, green: 0.16, blue: 0.21).opacity(0.76)
            if let tint {
                tint.opacity(tintStrength)
            }
        }
        .dockyGlassBorder(in: shape)
        .overlay {
            if !isWithinStack {
                shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            }
        }
    }
}

/// Rounded-square inset badge used on the leading edge of dock widget tiles
/// (such as the MON / 7 calendar block or task count block).
struct WidgetInsetBadge<Content: View>: View {
    let size: CGFloat
    var cornerRadius: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        let radius = cornerRadius ?? max(8, size * 0.24)
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.white.opacity(0.10))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.75)
            }
            .overlay {
                content()
            }
            .frame(width: size, height: size)
    }
}

/// Small rounded-square category/priority dot placed beside titles.
struct WidgetStatusDot: View {
    let color: Color
    var size: CGFloat = 7

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
    }
}

/// Circular translucent trailing action button (join video call, quick check,
/// new note, play/pause, etc.).
struct WidgetTrailingCircleButton: View {
    let systemName: String
    let size: CGFloat
    var tint: Color = .white
    var helpText: String? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(isHovered ? 0.24 : 0.15))
                Image(systemName: systemName)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(tint.opacity(0.95))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help(helpText ?? "")
    }
}

/// Expanded popover container: translucent dark frosted panel with title bar,
/// optional settings & close buttons, and clean padding.
struct WidgetPopoverShell<Content: View>: View {
    let title: String
    let cornerRadius: CGFloat
    var showsSettingsButton: Bool = true
    var padding: CGFloat = 16
    @ViewBuilder let content: () -> Content

    @Environment(\.widgetExpansionActions) private var actions

    var body: some View {
        let resolvedRadius = max(cornerRadius, 18)
        let shape = RoundedRectangle(cornerRadius: resolvedRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineLimit(1)

                Spacer(minLength: 0)

                if showsSettingsButton, let onOpenSettings = actions.onOpenSettings {
                    WidgetHeaderIconButton(systemName: "slider.horizontal.3", action: onOpenSettings)
                        .help("Settings")
                }

                if let onDismiss = actions.onDismiss {
                    WidgetHeaderIconButton(systemName: "xmark", action: onDismiss)
                        .help("Close")
                }
            }

            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                shape.fill(Color(red: 0.12, green: 0.11, blue: 0.12).opacity(0.84))
                    .background(.ultraThinMaterial, in: shape)
            }
        }
        .overlay {
            shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        }
        .clipShape(shape)
    }
}

struct WidgetHeaderIconButton: View {
    let systemName: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(isHovered ? 0.92 : 0.62))
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(isHovered ? 0.12 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

/// Pill action button used in popover subheaders (e.g. "Calendars...",
/// "All Lists...", "+ New Note").
struct WidgetPopoverPillButton: View {
    let title: String
    var systemImage: String? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Color.white.opacity(0.92))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.18 : 0.11))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}
