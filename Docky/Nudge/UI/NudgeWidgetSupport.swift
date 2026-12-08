//
//  NudgeWidgetSupport.swift
//  Docky
//
//  Pieces shared by the Google-backed widgets: the "Connect Google" call to
//  action (styled like WidgetPermissionCTAView) and the mapping from Nudge's
//  Google Calendar events to Docky's CalendarEventSnapshot.
//

import AppKit
import SwiftUI

extension CalendarEventSnapshot {
    init(google event: GoogleCalendarEventSnapshot) {
        let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(
            eventIdentifier: event.eventIdentifier,
            calendarIdentifier: event.calendarIdentifier,
            title: title.isEmpty ? "Untitled Event" : title,
            startDate: event.startDate,
            endDate: event.endDate,
            isAllDay: event.isAllDay,
            location: event.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            calendarTitle: event.calendarTitle,
            color: NSColor.fromNudgeHex(event.calendarColorHex) ?? .systemBlue,
            quickJoinURL: event.joinURL,
            openURL: event.sourceURL ?? URL(string: "https://calendar.google.com")
        )
    }
}

extension NSColor {
    /// `#RRGGBB` in sRGB, as Google Calendar reports calendar colours.
    static func fromNudgeHex(_ hex: String?) -> NSColor? {
        guard var value = hex?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let raw = UInt64(value, radix: 16) else { return nil }
        return NSColor(
            srgbRed: CGFloat((raw >> 16) & 0xFF) / 255,
            green: CGFloat((raw >> 8) & 0xFF) / 255,
            blue: CGFloat(raw & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Shown in a Google-backed widget while no Google account is connected.
/// Same layout rules as `WidgetPermissionCTAView`: icon, reason, and a
/// capsule button, stepping down as widget text grows.
struct GoogleConnectCTAView: View {
    let symbol: String
    let reason: String
    let renderedSpan: TileSpan
    var isExpanded: Bool = false

    @Environment(\.widgetTextScale) private var textScale
    private var bridge: NudgeBridge { .shared }

    private var showsReason: Bool {
        isExpanded || renderedSpan != .one
    }

    var body: some View {
        GeometryReader { proxy in
            let minSide = max(min(proxy.size.width, proxy.size.height), 1)
            let iconSize = min(max(minSide * (isExpanded ? 0.16 : 0.24), 16), isExpanded ? 40 : 30)
            let reasonSize = min(max(minSide * 0.11, 10), 14) * textScale
            let spacing = min(max(minSide * 0.06, 4), 12)

            ViewThatFits(in: .vertical) {
                stack(iconSize: iconSize, reasonSize: reasonSize, spacing: spacing, showsIcon: true, reasonLines: 2)
                stack(iconSize: iconSize, reasonSize: reasonSize, spacing: spacing, showsIcon: false, reasonLines: 2)
                stack(iconSize: iconSize, reasonSize: reasonSize, spacing: spacing, showsIcon: false, reasonLines: 1)
                stack(iconSize: iconSize, reasonSize: reasonSize, spacing: spacing, showsIcon: false, reasonLines: 0)
            }
            .padding(min(max(minSide * 0.1, 8), 20))
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func stack(iconSize: CGFloat, reasonSize: CGFloat, spacing: CGFloat, showsIcon: Bool, reasonLines: Int) -> some View {
        VStack(spacing: spacing) {
            if showsIcon {
                Image(systemName: symbol)
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .symbolRenderingMode(.hierarchical)
            }

            if showsReason, reasonLines > 0 {
                Text(reason)
                    .font(.system(size: reasonSize, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.66))
                    .multilineTextAlignment(.center)
                    .lineLimit(reasonLines)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: connect) {
                Text(bridge.isSigningIn ? "Waiting…" : "Connect Google")
                    .font(.system(size: reasonSize, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, reasonSize * 0.9)
                    .padding(.vertical, reasonSize * 0.5)
                    .background(Capsule().fill(Color.white.opacity(0.16)))
            }
            .buttonStyle(.plain)
            .disabled(bridge.isSigningIn)
        }
    }

    /// Signs straight in when a Google client is available; otherwise opens
    /// Settings → Nudge so one can be imported.
    private func connect() {
        if bridge.isOAuthClientConfigured {
            bridge.signIn()
        } else {
            SettingsNavigator.shared.requestPane(id: "nudge")
        }
    }
}
