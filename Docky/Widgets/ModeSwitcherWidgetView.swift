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
            if let layout = stripLayout(width: proxy.size.width, height: height, circle: circle, spacing: spacing, inset: inset) {
                HStack(spacing: spacing) {
                    assistantButton(size: circle)
                    modeRow(layout, height: height, circle: circle, spacing: spacing, available: proxy.size.width - inset * 2 - circle - spacing)
                }
                // Centered: whatever doesn't fit a whole circle is split evenly
                // on both sides instead of piling up before the divider.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .padding(.horizontal, inset)
            } else {
                compactButton(size: circle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        // Never paint into the neighboring tiles, whatever span the dock
        // gives the strip.
        .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
        .contentShape(.rect(cornerRadius: cornerRadius, style: .continuous))
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: store.activeModeID)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: store.pendingSwitch)
    }

    /// How much of the strip the width allows: the active mode as a
    /// capsule, a filled circle or (while switching) not at all, and the
    /// countdown with or without the target's name.
    private struct StripLayout {
        enum ActiveStyle { case capsule, circle, hidden }
        var active: ActiveStyle
        var showsOtherModes: Bool
        var countdownShowsName: Bool
    }

    /// The fullest strip that fits, shedding detail but keeping its shape
    /// (assistant, then mode-colored capsules and circles). A pending
    /// switch with friction is the widest state: on a four-tile strip it
    /// ends up as assistant · countdown · Stay. Nil when not even that fits
    /// (one tile, or an overflowing dock squeezing widgets to one tile):
    /// the one-circle compact button.
    private func stripLayout(width: CGFloat, height: CGFloat, circle: CGFloat, spacing: CGFloat, inset: CGFloat) -> StripLayout? {
        guard store.showsAdjacentModesInSwitcher, renderedSpan != .one else { return nil }
        let rungs: [StripLayout] = store.pendingSwitch == nil
            ? [
                StripLayout(active: .capsule, showsOtherModes: true, countdownShowsName: true),
                StripLayout(active: .circle, showsOtherModes: true, countdownShowsName: true),
            ]
            : [
                StripLayout(active: .capsule, showsOtherModes: true, countdownShowsName: true),
                StripLayout(active: .circle, showsOtherModes: false, countdownShowsName: true),
                StripLayout(active: .circle, showsOtherModes: false, countdownShowsName: false),
                StripLayout(active: .hidden, showsOtherModes: false, countdownShowsName: false),
            ]
        return rungs.first { estimatedWidth(of: $0, height: height, circle: circle, spacing: spacing, inset: inset) <= width }
    }

    /// Width of the fixed items (other mode circles fill what's left).
    private func estimatedWidth(of layout: StripLayout, height: CGFloat, circle: CGFloat, spacing: CGFloat, inset: CGFloat) -> CGFloat {
        var items: [CGFloat] = [circle]
        if let active = store.activeMode {
            switch layout.active {
            case .capsule: items.append(estimatedCapsuleWidth(name: active.name, height: height))
            case .circle: items.append(circle)
            case .hidden: break
            }
        }
        if let pending = store.pendingSwitch, let target = store.mode(id: pending.targetID) {
            items.append(estimatedCountdownWidth(target: target, showsName: layout.countdownShowsName, height: height))
            items.append(estimatedStayWidth(height: height))
        }
        return inset * 2 + items.reduce(0, +) + spacing * CGFloat(items.count - 1)
    }

    // MARK: Compact

    /// The active mode as one filled circle: hovering (or clicking when
    /// click-timer is off) opens the mode switcher menu above the dock,
    /// while clicking when click-timer is on toggles the focus session.
    private func compactButton(size: CGFloat) -> some View {
        CompactModeButton(size: size)
    }

    // MARK: Pieces

    private func assistantButton(size: CGFloat) -> some View {
        Button {
            StartMenuService.shared.dismiss()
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
    private func modeRow(_ layout: StripLayout, height: CGFloat, circle: CGFloat, spacing: CGFloat, available: CGFloat) -> some View {
        let pending = store.pendingSwitch
        let pendingTarget = pending.flatMap { store.mode(id: $0.targetID) }
        let active = store.activeMode
        let others = layout.showsOtherModes
            ? store.modes.filter { $0.id != store.activeModeID && $0.id != pending?.targetID }
            : []
        let step = circle + spacing
        // Every item after the first pays one spacing; the active mode
        // comes first. There's always an active mode while modes are on.
        let activeWidth: CGFloat = switch (layout.active, active) {
        case (.capsule, let active?): estimatedCapsuleWidth(name: active.name, height: height) + spacing
        case (.circle, _?): step
        default: 0
        }
        let pendingWidth = pendingTarget.map {
            estimatedCountdownWidth(target: $0, showsName: layout.countdownShowsName, height: height)
                + estimatedStayWidth(height: height) + spacing * 2
        } ?? 0
        let room = max(0, available - activeWidth - pendingWidth)
        // All circles if they fit; otherwise leave room for the "…" button
        // (and show it only if it fits too).
        let fitsAll = CGFloat(others.count) * step <= room
        let maxCircles = fitsAll ? others.count : max(0, Int((room - step) / step))

        HStack(spacing: spacing) {
            if let active {
                switch layout.active {
                case .capsule: activeCapsule(active, height: height)
                case .circle: activeCircle(active, size: circle)
                case .hidden: EmptyView()
                }
            }
            ForEach(Array(others.prefix(maxCircles)), id: \.id) { mode in
                modeCircle(mode, size: circle)
            }
            if !fitsAll, room >= step {
                overflowMenu(Array(others.dropFirst(maxCircles)), size: circle)
            }
            if let pending, let pendingTarget {
                countdownCapsule(target: pendingTarget, pending: pending, showsName: layout.countdownShowsName, height: height)
                stayButton(height: height)
            }
        }
    }

    private func activeCapsule(_ mode: FocusMode, height: CGFloat) -> some View {
        let drifting = store.isFocusModeEnabled && activity.isDrifting
        return capsule(
            name: mode.name,
            symbol: mode.resolvedSymbol,
            fill: Color(hex: mode.color) ?? .accentColor,
            pulses: drifting,
            height: height
        )
        .help(activeHelp(mode, drifting: drifting))
    }

    /// The active capsule without its name, for a strip too narrow for it.
    private func activeCircle(_ mode: FocusMode, size: CGFloat) -> some View {
        let drifting = store.isFocusModeEnabled && activity.isDrifting
        return Button {
            handleActiveModeTap()
        } label: {
            ZStack {
                Circle().fill(Color(hex: mode.color) ?? .accentColor)
                Image(systemName: mode.resolvedSymbol)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
                if let session = store.focusSession {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Circle()
                            .trim(from: 0, to: 1 - session.progress(at: context.date))
                            .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(1.5)
                    }
                }
            }
            .frame(width: size, height: size)
            .overlay {
                if drifting {
                    Circle().stroke(.white.opacity(0.9), lineWidth: 2)
                        .modifier(PulseModifier())
                }
            }
        }
        .buttonStyle(.plain)
        .help(activeHelp(mode, drifting: drifting))
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private func handleActiveModeTap() {
        StartMenuService.shared.dismiss()
        if store.startsTimerOnModeClick {
            store.toggleFocus()
        } else if store.focusSession != nil {
            store.stopFocus()
        }
    }

    private func activeHelp(_ mode: FocusMode, drifting: Bool) -> String {
        if drifting {
            return "You've drifted from \(mode.name)."
        }
        if store.startsTimerOnModeClick {
            return store.focusSession == nil
                ? "\(mode.name): click to start a focus session"
                : "\(mode.name): click to stop the focus session"
        }
        return mode.name
    }

    private func capsule(name: String, symbol: String, fill: Color, pulses: Bool, height: CGFloat) -> some View {
        Button {
            handleActiveModeTap()
        } label: {
            HStack(spacing: height * 0.18) {
                Image(systemName: symbol)
                    .font(.system(size: height * 0.38, weight: .semibold))
                Text(name)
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
            .background(Capsule().fill(fill))
            .overlay {
                if pulses {
                    Capsule().stroke(.white.opacity(0.9), lineWidth: 2)
                        .modifier(PulseModifier())
                }
            }
        }
        .buttonStyle(.plain)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private func modeCircle(_ mode: FocusMode, size: CGFloat) -> some View {
        let heldCount = hub.heldCount(forMode: mode.id)
        return Button {
            StartMenuService.shared.dismiss()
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
        ModeOverflowButton(modes: modes, size: size)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private func countdownCapsule(target: FocusMode, pending: ModeStore.PendingSwitch, showsName: Bool, height: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let progress = pending.progress(at: context.date)
            let remaining = Int(pending.remaining(at: context.date).rounded(.up))
            HStack(spacing: height * 0.18) {
                Image(systemName: target.resolvedSymbol)
                    .font(.system(size: height * 0.38, weight: .semibold))
                if showsName {
                    Text(target.name)
                        .font(.system(size: height * 0.36, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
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
                StartMenuService.shared.dismiss()
                store.requestSwitch(to: target.id, source: .user)
            }
        }
        .help(pending.allowsSkip ? "Click to skip the wait" : "Switching to \(target.name)…")
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }

    private func stayButton(height: CGFloat) -> some View {
        Button {
            StartMenuService.shared.dismiss()
            store.cancelPendingSwitch()
        } label: {
            Text("Stay")
                .font(.system(size: height * 0.36, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, height * 0.38)
                .frame(height: height)
                .background(Capsule().fill(.white))
        }
        .buttonStyle(.plain)
        // The active mode can be hidden while switching on a narrow strip.
        .help(store.activeMode.map { "Stay in \($0.name)" } ?? "Stay")
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }

    // MARK: Sizing

    private func textWidth(_ text: String, size: CGFloat, weight: NSFont.Weight, monospacedDigits: Bool = false) -> CGFloat {
        let font = monospacedDigits
            ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private func estimatedCapsuleWidth(name: String, height: CGFloat) -> CGFloat {
        let text = textWidth(name, size: height * 0.36, weight: .semibold)
        let timer: CGFloat = store.focusSession == nil ? 0 : height * 0.18 + height * 0.9
        // horizontal padding + symbol + symbol/text spacing + text (+ timer)
        return height * 0.38 * 2 + height * 0.5 + height * 0.18 + text + timer
    }

    private func estimatedCountdownWidth(target: FocusMode, showsName: Bool, height: CGFloat) -> CGFloat {
        let name = showsName ? height * 0.18 + textWidth(target.name, size: height * 0.36, weight: .semibold) : 0
        let time = textWidth("0:00", size: height * 0.34, weight: .medium, monospacedDigits: true)
        // horizontal padding + symbol (+ spacing + name) + spacing + time
        return height * 0.38 * 2 + height * 0.5 + name + height * 0.18 + time
    }

    private func estimatedStayWidth(height: CGFloat) -> CGFloat {
        height * 0.38 * 2 + textWidth("Stay", size: height * 0.36, weight: .semibold)
    }
}

/// The "…" for modes that don't fit the strip. Hovering it (after the
/// window-preview hover delay) or clicking it opens the overflow modes in
/// the window-preview popover's list layout; picking one switches to it.
private struct ModeOverflowButton: View {
    static let sourceID = "mode-strip-overflow"

    let modes: [FocusMode]
    let size: CGFloat

    /// The button's frame in the dock window's hosting view, the space
    /// `WindowPreviewWindowController` converts to screen coordinates.
    @State private var frameInDock: CGRect = .zero
    @State private var hoverTask: Task<Void, Never>?

    private var popoverEdge: NSRectEdge {
        let position = DockyPreferences.shared.windowPosition
            .resolved(systemOrientation: DockSettingsService.shared.orientation)
        switch position {
        case .bottom: return .maxY
        case .top: return .minY
        case .left: return .maxX
        case .right: return .minX
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(Color.primary.opacity(0.09))
            Image(systemName: "ellipsis")
                .font(.system(size: size * 0.36, weight: .bold))
                .foregroundStyle(Color.primary.opacity(0.55))
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { newFrame in
            frameInDock = newFrame
        }
        .onHover { isHovering in
            hoverTask?.cancel()
            hoverTask = nil
            guard isHovering else {
                WindowPreviewWindowController.shared.requestDismiss(sourceTileID: Self.sourceID)
                return
            }
            let delay = DockyPreferences.shared.windowPreviewHoverDelay
            hoverTask = Task { @MainActor in
                if delay > 0 {
                    try? await Task.sleep(for: .seconds(delay))
                }
                guard !Task.isCancelled else { return }
                present()
            }
        }
        .onTapGesture {
            hoverTask?.cancel()
            hoverTask = nil
            present()
        }
        .onChange(of: modes.map(\.id)) { _ in
            // The strip reflowed (mode switched, width changed) while the
            // list was up; it would now offer the wrong modes.
            WindowPreviewWindowController.shared.dismiss(sourceTileID: Self.sourceID)
        }
        .onDisappear {
            hoverTask?.cancel()
            hoverTask = nil
            WindowPreviewWindowController.shared.dismiss(sourceTileID: Self.sourceID)
        }
        .accessibilityLabel(Text("More modes"))
        .accessibilityAddTraits(.isButton)
    }

    private func present() {
        guard !DockEditModeService.shared.isActive else { return }
        StartMenuService.shared.dismiss()
        WindowPreviewWindowController.shared.presentModes(
            modes,
            sourceTileID: Self.sourceID,
            sourceFrame: frameInDock,
            preferredEdge: popoverEdge
        )
    }
}

/// Compact single-circle mode button used when "Current mode only" is chosen
/// or when the dock squeezes widgets to 1 tile. Hovering opens the mode list
/// above the dock; tapping switches modes (or toggles focus when click-timer
/// is enabled).
private struct CompactModeButton: View {
    static let sourceID = "mode-strip-compact"

    let size: CGFloat

    @Bindable private var store = ModeStore.shared
    @Bindable private var hub = NotificationHub.shared
    @Bindable private var activity = ActivityEngine.shared
    @State private var frameInDock: CGRect = .zero
    @State private var hoverTask: Task<Void, Never>?

    private var popoverEdge: NSRectEdge {
        let position = DockyPreferences.shared.windowPosition
            .resolved(systemOrientation: DockSettingsService.shared.orientation)
        switch position {
        case .bottom: return .maxY
        case .top: return .minY
        case .left: return .maxX
        case .right: return .minX
        }
    }

    private var selectableModes: [FocusMode] {
        store.modes.filter { $0.id != store.activeModeID }
    }

    var body: some View {
        let active = store.activeMode
        let pending = store.pendingSwitch
        let pendingTarget = pending.flatMap { store.mode(id: $0.targetID) }
        let heldTotal = hub.held.count
        let drifting = store.isFocusModeEnabled && activity.isDrifting

        ZStack(alignment: .topTrailing) {
            ZStack {
                Circle().fill(active.flatMap { Color(hex: $0.color) } ?? Color.primary.opacity(0.09))
                Image(systemName: active?.resolvedSymbol ?? "sparkles")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(active == nil ? Color.primary.opacity(0.75) : .white)
                if let pending, let pendingTarget {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                        Circle()
                            .trim(from: 0, to: pending.progress(at: context.date))
                            .stroke(Color(hex: pendingTarget.color) ?? .white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(1.5)
                    }
                } else if let session = store.focusSession {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Circle()
                            .trim(from: 0, to: 1 - session.progress(at: context.date))
                            .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(1.5)
                    }
                }
            }
            .frame(width: size, height: size)
            .overlay {
                if drifting {
                    Circle().stroke(.white.opacity(0.9), lineWidth: 2)
                        .modifier(PulseModifier())
                }
            }
            if heldTotal > 0 {
                Text("\(min(heldTotal, 99))")
                    .font(.system(size: size * 0.24, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, size * 0.1)
                    .frame(minWidth: size * 0.36, minHeight: size * 0.36)
                    .background(Capsule().fill(.red))
                    .offset(x: size * 0.04, y: -size * 0.04)
            }
        }
        .contentShape(Circle())
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { newFrame in
            frameInDock = newFrame
        }
        .onHover { isHovering in
            hoverTask?.cancel()
            hoverTask = nil
            guard isHovering else {
                WindowPreviewWindowController.shared.requestDismiss(sourceTileID: Self.sourceID)
                return
            }
            let delay = DockyPreferences.shared.windowPreviewHoverDelay
            hoverTask = Task { @MainActor in
                if delay > 0 {
                    try? await Task.sleep(for: .seconds(delay))
                }
                guard !Task.isCancelled else { return }
                presentModePicker()
            }
        }
        .onTapGesture {
            StartMenuService.shared.dismiss()
            if store.startsTimerOnModeClick {
                store.toggleFocus()
            } else if store.focusSession != nil {
                store.stopFocus()
            } else {
                hoverTask?.cancel()
                hoverTask = nil
                presentModePicker()
            }
        }
        .onDisappear {
            hoverTask?.cancel()
            hoverTask = nil
            WindowPreviewWindowController.shared.dismiss(sourceTileID: Self.sourceID)
        }
        .help(helpText(active: active, pendingTarget: pendingTarget))
        .popover(isPresented: Binding(
            get: { hub.presentedNotification?.heldForModeID.flatMap { store.mode(id: $0) } != nil },
            set: { if !$0 { hub.dismissPresentation() } }
        ), arrowEdge: .top) {
            if let held = hub.presentedNotification,
               let mode = held.heldForModeID.flatMap({ store.mode(id: $0) }) {
                HeldNotificationCard(notification: held, mode: mode)
            }
        }
    }

    private func presentModePicker() {
        guard !DockEditModeService.shared.isActive, !selectableModes.isEmpty else { return }
        WindowPreviewWindowController.shared.presentModes(
            selectableModes,
            sourceTileID: Self.sourceID,
            sourceFrame: frameInDock,
            preferredEdge: popoverEdge
        )
    }

    private func helpText(active: FocusMode?, pendingTarget: FocusMode?) -> String {
        if let pendingTarget { return "Switching to \(pendingTarget.name)…" }
        guard let active else { return "Modes" }
        if store.startsTimerOnModeClick {
            return store.focusSession == nil
                ? "\(active.name): click to start a focus session"
                : "\(active.name): click to stop the focus session"
        }
        return "\(active.name) — hover or click to switch modes"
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
        let seconds = store.isFocusModeEnabled ? Int(mode.resolvedFrictionSeconds) : 0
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
