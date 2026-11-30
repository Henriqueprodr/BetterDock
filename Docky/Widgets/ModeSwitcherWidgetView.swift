//
//  ModeSwitcherWidgetView.swift
//  Docky
//
//  The leading segment of the AI-native dock: an assistant button, the
//  active mode as a filled capsule (symbol + name), the other modes as
//  round buttons, and, when switching into a gated mode, a countdown
//  capsule with a progress fill next to a white "Stay" button. A mode
//  holding notifications shows a badge, and the newest held notification
//  pops up above its mode ("held for Social" · Later · Go to Social).
//

import AppKit
import SwiftUI

struct ModeSwitcherWidgetView: View {
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan

    @Bindable private var store = ModeStore.shared
    @Bindable private var hub = NotificationHub.shared
    @Bindable private var activity = ActivityEngine.shared
    // Neutral circles use the dock's own light/dark scheme (Color.primary);
    // mode colors and the white Stay button stay fixed.

    var body: some View {
        GeometryReader { proxy in
            let height = min(proxy.size.height * 0.72, 46)
            let circle = height * 0.92
            let spacing = height * 0.16
            let inset = height * 0.12
            HStack(spacing: spacing) {
                assistantButton(size: circle)
                modeRow(height: height, circle: circle, spacing: spacing, available: proxy.size.width - inset * 2 - circle - spacing)
            }
            // Centered: whatever doesn't fit a whole circle is split evenly
            // on both sides instead of piling up before the divider.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.horizontal, inset)
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: store.activeModeID)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: store.pendingSwitch)
    }

    // MARK: Pieces

    private func assistantButton(size: CGFloat) -> some View {
        Button {
            ModeCommandBar.shared.show()
        } label: {
            ZStack {
                Circle().fill(Color.primary.opacity(0.09))
                Image(systemName: store.focusSession == nil ? "sparkles" : "timer")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.75))
                if let session = store.focusSession {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Circle()
                            .trim(from: 0, to: 1 - session.progress(at: context.date))
                            .stroke(Color(hex: store.activeMode?.color) ?? .white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(1.5)
                    }
                }
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.plain)
        .help(store.focusSession == nil ? "Ask Claude or edit modes" : "Focus session running")
    }

    @ViewBuilder
    private func modeRow(height: CGFloat, circle: CGFloat, spacing: CGFloat, available: CGFloat) -> some View {
        let pending = store.pendingSwitch
        let modes = store.modes
        let active = store.activeMode
        let others = modes.filter { $0.id != store.activeModeID && $0.id != pending?.targetID }
        // Every item after the first pays one spacing; the capsules come first.
        let capsuleWidth = active.map { estimatedCapsuleWidth(for: $0, height: height) + spacing } ?? 0
        let pendingWidth = pending.map { estimatedPendingWidth(targetID: $0.targetID, height: height) + spacing * 2 } ?? 0
        let room = max(0, available - capsuleWidth - pendingWidth)
        let step = circle + spacing
        // All circles if they fit; otherwise leave room for the "…" button.
        let maxCircles = CGFloat(others.count) * step <= room
            ? others.count
            : max(0, Int((room - step) / step))

        HStack(spacing: spacing) {
            if let active {
                activeCapsule(active, height: height)
            }
            ForEach(Array(others.prefix(maxCircles)), id: \.id) { mode in
                modeCircle(mode, size: circle)
            }
            if others.count > maxCircles {
                overflowMenu(Array(others.dropFirst(maxCircles)), size: circle)
            }
            if let pending, let target = store.mode(id: pending.targetID) {
                countdownCapsule(target: target, pending: pending, height: height)
                stayButton(height: height)
            }
        }
    }

    private func activeCapsule(_ mode: FocusMode, height: CGFloat) -> some View {
        let drifting = activity.isDrifting
        return Button {
            store.toggleFocus()
        } label: {
            HStack(spacing: height * 0.18) {
                Image(systemName: mode.resolvedSymbol)
                    .font(.system(size: height * 0.38, weight: .semibold))
                Text(mode.name)
                    .font(.system(size: height * 0.36, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                if let session = store.focusSession {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text("\(Int((session.remaining(at: context.date) / 60).rounded(.up)))m")
                            .font(.system(size: height * 0.3, weight: .medium).monospacedDigit())
                            .opacity(0.8)
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, height * 0.38)
            .frame(height: height)
            .background(Capsule().fill(Color(hex: mode.color) ?? .accentColor))
            .overlay {
                if drifting {
                    Capsule().stroke(.white.opacity(0.9), lineWidth: 2)
                        .modifier(PulseModifier())
                }
            }
        }
        .buttonStyle(.plain)
        .help(drifting ? "You've drifted from \(mode.name). Click to start a focus session." : "\(mode.name): click to start or stop a focus session")
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private func modeCircle(_ mode: FocusMode, size: CGFloat) -> some View {
        let heldCount = hub.heldCount(forMode: mode.id)
        return Button {
            store.requestSwitch(to: mode.id, source: .user)
        } label: {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    Circle().fill(Color.primary.opacity(0.09))
                    Image(systemName: mode.resolvedSymbol)
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.55))
                }
                .frame(width: size, height: size)
                if heldCount > 0 {
                    Text("\(min(heldCount, 99))")
                        .font(.system(size: size * 0.24, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, size * 0.1)
                        .frame(minWidth: size * 0.36, minHeight: size * 0.36)
                        .background(Capsule().fill(Color(hex: mode.color) ?? .red))
                        .offset(x: size * 0.08, y: -size * 0.08)
                }
            }
        }
        .buttonStyle(.plain)
        .help(mode.name)
        .popover(isPresented: Binding(
            get: { hub.presentedNotification?.heldForModeID == mode.id },
            set: { if !$0 { hub.dismissPresentation() } }
        ), arrowEdge: .top) {
            if let held = hub.presentedNotification {
                HeldNotificationCard(notification: held, mode: mode)
            }
        }
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private func overflowMenu(_ modes: [FocusMode], size: CGFloat) -> some View {
        Menu {
            ForEach(modes, id: \.id) { mode in
                Button {
                    store.requestSwitch(to: mode.id, source: .user)
                } label: {
                    Label(mode.name, systemImage: mode.resolvedSymbol)
                }
            }
        } label: {
            ZStack {
                Circle().fill(Color.primary.opacity(0.09))
                Image(systemName: "ellipsis")
                    .font(.system(size: size * 0.36, weight: .bold))
                    .foregroundStyle(Color.primary.opacity(0.55))
            }
            .frame(width: size, height: size)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func countdownCapsule(target: FocusMode, pending: ModeStore.PendingSwitch, height: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let progress = pending.progress(at: context.date)
            let remaining = Int(pending.remaining(at: context.date).rounded(.up))
            HStack(spacing: height * 0.18) {
                Image(systemName: target.resolvedSymbol)
                    .font(.system(size: height * 0.38, weight: .semibold))
                Text(target.name)
                    .font(.system(size: height * 0.36, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                Text(String(format: "%d:%02d", remaining / 60, remaining % 60))
                    .font(.system(size: height * 0.34, weight: .medium).monospacedDigit())
                    .opacity(0.65)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, height * 0.38)
            .frame(height: height)
            .background {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        // A faded track in the mode's color keeps the white
                        // text readable on light and dark docks alike.
                        Capsule().fill((Color(hex: target.color) ?? .red).opacity(0.45))
                        Rectangle()
                            .fill(Color(hex: target.color) ?? .red)
                            .frame(width: proxy.size.width * progress)
                    }
                    .clipShape(Capsule())
                }
            }
            .onTapGesture {
                store.requestSwitch(to: target.id, source: .user)
            }
        }
        .help(pending.allowsSkip ? "Click to skip the wait" : "Switching to \(target.name)…")
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }

    private func stayButton(height: CGFloat) -> some View {
        Button {
            store.cancelPendingSwitch()
        } label: {
            Text("Stay")
                .font(.system(size: height * 0.36, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, height * 0.5)
                .frame(height: height)
                .background(Capsule().fill(.white))
        }
        .buttonStyle(.plain)
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }

    // MARK: Sizing

    private func estimatedCapsuleWidth(for mode: FocusMode, height: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: height * 0.36, weight: .semibold)
        let text = (mode.name as NSString).size(withAttributes: [.font: font]).width
        let timer: CGFloat = store.focusSession == nil ? 0 : height * 0.18 + height * 0.9
        // horizontal padding + symbol + symbol/text spacing + text (+ timer)
        return height * 0.38 * 2 + height * 0.5 + height * 0.18 + ceil(text) + timer
    }

    private func estimatedPendingWidth(targetID: String, height: CGFloat) -> CGFloat {
        guard let target = store.mode(id: targetID) else { return 0 }
        let font = NSFont.systemFont(ofSize: height * 0.36, weight: .semibold)
        let text = (target.name as NSString).size(withAttributes: [.font: font]).width
        let countdown = height * 0.38 * 2 + height * 0.5 + height * 0.18 * 2 + ceil(text) + height * 0.9
        let stay = height * 0.5 * 2 + height * 0.9
        return countdown + stay
    }
}

/// The popover from the screenshot: a held notification with its AI tag.
struct HeldNotificationCard: View {
    let notification: HeldNotification
    let mode: FocusMode

    @Bindable private var store = ModeStore.shared

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AppIconView(bundleIdentifier: notification.bundleIdentifier)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(notification.sender ?? notification.appName)
                        .font(.headline)
                    Text(notification.contextLine(heldFor: mode.name))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(notification.body)
                    .font(.body)
                    .lineLimit(3)
                if let tag = notification.tag {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle")
                        Text(tag.label).fontWeight(.semibold)
                        if let detail = tag.detail {
                            Text("· \(detail)").foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(Color.purple)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.purple.opacity(0.1)))
                }
                HStack(spacing: 8) {
                    Button("Later") {
                        NotificationHub.shared.dismissPresentation()
                    }
                    .buttonStyle(.bordered)
                    Button(goTitle) {
                        NotificationHub.shared.dismissPresentation()
                        store.requestSwitch(to: mode.id, source: .notification)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: mode.color) ?? .red)
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(width: 400, alignment: .leading)
    }

    private var goTitle: String {
        let seconds = Int(mode.resolvedFrictionSeconds)
        return seconds > 0 ? "Go to \(mode.name) (\(seconds)s wait)" : "Go to \(mode.name)"
    }
}

struct AppIconView: View {
    let bundleIdentifier: String?

    var body: some View {
        if let bundleIdentifier {
            Image(nsImage: IconCacheService.shared.icon(forBundleIdentifier: bundleIdentifier))
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "bell.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(.secondary)
        }
    }
}

private struct PulseModifier: ViewModifier {
    @State private var on = false

    func body(content: Content) -> some View {
        content
            .opacity(on ? 0.15 : 0.9)
            .scaleEffect(on ? 1.06 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

extension Color {
    /// `#RRGGBB` → Color; nil for missing or malformed input.
    init?(hex: String?) {
        guard let hex, let color = SettingsRegistry.color(fromHex: hex) else { return nil }
        self.init(red: color.red, green: color.green, blue: color.blue)
    }
}
