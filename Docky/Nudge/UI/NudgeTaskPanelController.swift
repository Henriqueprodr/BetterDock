//
//  NudgeTaskPanelController.swift
//  Docky
//
//  Nudge's floating task panel, opt-in: a corner (or freely placed) window
//  listing Google Tasks, in Docky's materials. Its state (enabled, corner,
//  free position, display, size, opacity, list) persists through Nudge's
//  TaskPanelStore.
//

import AppKit
import SwiftUI

final class NudgeTaskPanelController: NSObject, NSWindowDelegate {
    static let shared = NudgeTaskPanelController()

    static let panelWidth: CGFloat = 340
    static let compactHeight: CGFloat = 146
    static let edgeInset: CGFloat = 16

    private var window: NudgeTaskPanelWindow?
    private let screens = SystemScreenProvider()
    private var isApplyingFrame = false
    private var persistTask: Task<Void, Never>?

    private var store: TaskPanelStore? { NudgeBridge.shared.engine?.taskStore }
    private var presentationSettings: PresentationSettings? { NudgeBridge.shared.engine?.presentationSettings }

    var isVisible: Bool { window?.isVisible ?? false }

    // MARK: Showing

    func show() {
        store?.setEnabled(true)
        showWindow()
    }

    func hide() {
        flushPersistence()
        store?.setEnabled(false)
        window?.orderOut(nil)
    }

    func restoreIfEnabled() {
        guard store?.state.isEnabled == true else { return }
        showWindow()
    }

    func recoverAfterLifecycleChange() {
        reposition()
    }

    private func showWindow() {
        guard let store else { return }
        let window = window ?? makeWindow(store: store)
        self.window = window
        applyCollectionBehavior()
        reposition()
        window.orderFrontRegardless()
    }

    private func makeWindow(store: TaskPanelStore) -> NudgeTaskPanelWindow {
        let window = NudgeTaskPanelWindow(contentRect: CGRect(origin: .zero, size: CGSize(width: Self.panelWidth, height: 254)))
        window.delegate = self
        window.contentView = NSHostingView(rootView: NudgeTaskPanelView(
            store: store,
            onHide: { [weak self] in self?.hide() },
            onToggleDisplayMode: { [weak self] in self?.toggleDisplayMode() }
        ))
        return window
    }

    // MARK: Settings

    func setCorner(_ corner: ScreenCorner) {
        store?.setCorner(corner)
        reposition()
    }

    func setPlacementMode(_ mode: TaskPanelState.PlacementMode) {
        guard let store, store.state.placementMode != mode else { return }
        if mode == .custom, store.state.normalizedPosition == nil, let window, let screen = targetScreen() {
            let position = ScreenPlacement.normalizedPosition(for: window.frame, in: screen.visibleFrame, edgeInset: Self.edgeInset)
            store.setCustomPlacement(screenIdentifier: screen.id, position: position)
        } else {
            store.setPlacementMode(mode)
        }
        reposition()
    }

    func setDisplayMode(_ mode: TaskPanelState.DisplayMode) {
        store?.setDisplayMode(mode)
        reposition()
    }

    func setScreenIdentifier(_ identifier: String?) {
        store?.setScreenIdentifier(identifier)
        reposition()
    }

    func setOpacity(_ opacity: Double) {
        store?.setOpacity(opacity)
    }

    func resetPosition() {
        store?.resetPosition()
        reposition()
    }

    func applyCollectionBehavior() {
        guard let window else { return }
        var behavior: NSWindow.CollectionBehavior = [.ignoresCycle]
        if presentationSettings?.taskPanelJoinsAllSpaces ?? true { behavior.insert(.canJoinAllSpaces) }
        if presentationSettings?.taskPanelOverFullScreen ?? false { behavior.insert(.fullScreenAuxiliary) }
        window.collectionBehavior = behavior
    }

    var availableScreens: [ScreenDescriptor] { screens.screens }

    private func toggleDisplayMode() {
        guard let store else { return }
        setDisplayMode(store.state.displayMode == .compact ? .expanded : .compact)
    }

    // MARK: Geometry

    private func reposition() {
        guard let window, let store, let screen = targetScreen() else { return }
        let state = store.state
        window.isMovableByWindowBackground = state.placementMode == .custom
        let maxHeight = max(screen.visibleFrame.height - Self.edgeInset * 2, 1)
        let height = min(state.displayMode == .compact ? Self.compactHeight : CGFloat(state.expandedHeight), maxHeight)
        let size = CGSize(width: min(Self.panelWidth, screen.visibleFrame.width - Self.edgeInset * 2), height: height)
        window.minSize = CGSize(width: size.width, height: min(Self.compactHeight, maxHeight))
        window.maxSize = CGSize(width: size.width, height: state.displayMode == .compact ? min(Self.compactHeight, maxHeight) : maxHeight)

        let frame: CGRect
        if state.placementMode == .custom, let position = state.normalizedPosition {
            frame = ScreenPlacement.customFrame(contentSize: size, in: screen.visibleFrame, normalizedPosition: position, edgeInset: Self.edgeInset)
        } else {
            frame = ScreenPlacement.cornerFrame(contentSize: size, in: screen.visibleFrame, corner: state.corner, edgeInset: Self.edgeInset)
        }
        isApplyingFrame = true
        window.setFrame(frame, display: true)
        isApplyingFrame = false
    }

    private func targetScreen() -> ScreenDescriptor? {
        if let identifier = store?.state.screenIdentifier,
           let selected = screens.screens.first(where: { $0.id == identifier }) {
            return selected
        }
        return screens.mainScreen ?? screens.screens.first
    }

    private func screen(containingMostOf frame: CGRect) -> ScreenDescriptor? {
        screens.screens.max { lhs, rhs in
            area(frame.intersection(lhs.visibleFrame)) < area(frame.intersection(rhs.visibleFrame))
        }
    }

    private func area(_ rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }

    func windowDidMove(_ notification: Notification) {
        guard !isApplyingFrame, let window, !window.inLiveResize, let store else { return }
        guard store.state.placementMode == .custom else {
            reposition()
            return
        }
        guard let screen = screen(containingMostOf: window.frame) ?? targetScreen() else { return }
        let position = ScreenPlacement.normalizedPosition(for: window.frame, in: screen.visibleFrame, edgeInset: Self.edgeInset)
        store.setCustomPlacement(screenIdentifier: screen.id, position: position, persist: false)
        schedulePersistence()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard !isApplyingFrame, let window, let store, store.state.displayMode == .expanded else {
            reposition()
            return
        }
        store.setExpandedHeight(Double(max(window.frame.height, Self.compactHeight)), persist: true)
        reposition()
    }

    private func schedulePersistence() {
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.store?.persistCurrentState()
            self?.persistTask = nil
        }
    }

    private func flushPersistence() {
        guard persistTask != nil else { return }
        persistTask?.cancel()
        persistTask = nil
        store?.persistCurrentState()
    }
}

final class NudgeTaskPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .utilityWindow
    }
}

struct NudgeTaskPanelView: View {
    let store: TaskPanelStore
    let onHide: () -> Void
    let onToggleDisplayMode: () -> Void

    @Environment(\.widgetTextScale) private var textScale
    private var bridge: NudgeBridge { .shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            GeometryReader { proxy in
                let layout = NudgeTaskListMetrics(size: CGSize(width: proxy.size.width, height: max(proxy.size.height, 300)), textScale: textScale)
                VStack(alignment: .leading, spacing: 10) {
                    header
                    if !bridge.isConnected && store.tasks.isEmpty {
                        GoogleConnectCTAView(symbol: "checklist", reason: "Show your Google Tasks.", renderedSpan: .four, isExpanded: true)
                    } else {
                        NudgeTaskListView(
                            tasks: store.visibleTasks(inList: store.state.selectedTaskListID),
                            title: store.selectedTaskList?.title ?? "Tasks",
                            showsListNames: store.state.selectedTaskListID == nil && store.taskLists.count > 1,
                            layout: layout,
                            now: context.date
                        )
                    }
                }
                .padding(14)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(store.state.opacity)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Menu {
                Button("All Lists") { store.selectTaskList(nil) }
                if !store.taskLists.isEmpty { Divider() }
                ForEach(store.taskLists) { list in
                    Button(list.title) { store.selectTaskList(list.id) }
                }
            } label: {
                Label(store.selectedTaskList?.title ?? "All Lists", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 12, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer(minLength: 0)

            Button {
                bridge.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .help("Refresh")

            Button(action: onToggleDisplayMode) {
                Image(systemName: store.state.displayMode == .compact ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
            }
            .buttonStyle(.plain)
            .help(store.state.displayMode == .compact ? "Expand" : "Compact")

            Button(action: onHide) {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .help("Hide Task Panel")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Color.primary.opacity(0.7))
    }
}
