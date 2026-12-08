//
//  WidgetExpansionWindowController.swift
//  Docky
//

import AppKit
import Combine
import SwiftUI

final class WidgetExpansionWindowController: NSWindowController, ObservableObject {
    static let shared = WidgetExpansionWindowController()

    @Published private(set) var activeSourceTileID: String?

    private static let contentPadding: CGFloat = 10
    private static let animationDuration: TimeInterval = 0.18
    private static let slideOffset: CGFloat = 12
    private static let minimumExpansionBaseTileSize: CGFloat = 86

    private var currentTileID: String?
    private var currentWidget: WidgetTile?
    private var currentSourceFrame: CGRect = .zero
    private var isPinned = false
    private var isPreviewHovered = false
    private var isHoldingDockVisible = false
    private weak var heldMainWindow: MainWindow?
    private var pendingDismissTask: Task<Void, Never>?
    private var dismissAnimationTask: Task<Void, Never>?
    private var localDismissMonitor: Any?
    private var globalDismissMonitor: Any?
    private var escapeKeyMonitor: Any?
    private var dismissMonitorsInstalledAt: TimeInterval = 0

    private init() {
        let window = KeyableExpansionPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.level = .mainMenu
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.hidesOnDeactivate = false
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func togglePinned(
        widget: WidgetTile,
        sourceTileID: String,
        sourceFrame: CGRect,
        cornerRadius: CGFloat,
        renderedSpan: TileSpan
    ) {
        if currentTileID == sourceTileID, isPinned, window?.isVisible == true {
            dismiss(sourceTileID: sourceTileID)
            return
        }
        present(
            widget: widget,
            sourceTileID: sourceTileID,
            sourceFrame: sourceFrame,
            cornerRadius: cornerRadius,
            renderedSpan: renderedSpan,
            isPinned: true
        )
    }

    func present(
        widget: WidgetTile,
        sourceTileID: String,
        sourceFrame: CGRect,
        cornerRadius: CGFloat,
        renderedSpan: TileSpan,
        isPinned: Bool = false
    ) {
        guard let window else { return }

        // Don't let a hover re-present clobber an already-open pinned popover for the same tile.
        if !isPinned, currentTileID == sourceTileID, self.isPinned, window.isVisible {
            return
        }

        currentTileID = sourceTileID
        currentWidget = widget
        currentSourceFrame = sourceFrame
        self.isPinned = isPinned
        activeSourceTileID = sourceTileID
        pendingDismissTask?.cancel()
        pendingDismissTask = nil
        dismissAnimationTask?.cancel()
        dismissAnimationTask = nil
        beginDockVisibilityHoldIfNeeded()

        if isPinned {
            installPinnedDismissMonitors()
        } else {
            removePinnedDismissMonitors()
        }

        let resolvedTileSize = max(1, min(
            sourceFrame.height,
            sourceFrame.width / CGFloat(max(renderedSpan.rawValue, 1))
        ))
        let baseTileSize = max(Self.minimumExpansionBaseTileSize, resolvedTileSize)
        let extent = widget.kind.expansionExtent
        let size = CGSize(
            width: baseTileSize * CGFloat(extent.widthTiles),
            height: baseTileSize * CGFloat(extent.heightTiles)
        )
        let windowSize = CGSize(
            width: size.width + Self.contentPadding * 2,
            height: size.height + Self.contentPadding * 2
        )

        let expandedRenderedSpan = TileSpan(
            rawValue: min(max(extent.widthTiles, 1), TileSpan.four.rawValue)
        ) ?? .four

        let actions = WidgetExpansionActions(
            onDismiss: { [weak self] in
                self?.dismissCurrent()
            },
            onOpenSettings: { [weak self] in
                guard let self else { return }
                let capturedWidget = widget
                let capturedTileID = sourceTileID
                let capturedFrame = sourceFrame
                self.dismissCurrent()
                if capturedWidget.kind.hasConfigurableSettings {
                    WidgetSettingsPanelController.shared.present(
                        widget: capturedWidget,
                        tileID: capturedTileID,
                        sourceFrame: capturedFrame
                    )
                } else if case let .docky(id) = capturedWidget.kind, id == .nudgeAgenda || id == .nudgeTasks {
                    SettingsNavigator.shared.requestPane(id: "nudge")
                }
            }
        )

        let rootView = ZStack {
            Color.clear

            WidgetTileView(
                tile: widget,
                cornerRadius: max(cornerRadius, 18),
                renderedSpan: expandedRenderedSpan,
                isWithinStack: false,
                isExpanded: true,
                isExpandedPreviewOpen: true
            )
            .environment(\.widgetExpansionActions, actions)
            .frame(width: size.width, height: size.height)
            .padding(Self.contentPadding)
        }
        .frame(width: windowSize.width, height: windowSize.height)
        .contentShape(Rectangle())
        .onHover { isHovering in
            WidgetExpansionWindowController.shared.setPreviewHovered(isHovering, sourceTileID: sourceTileID)
        }

        let finalOrigin = frameOrigin(for: windowSize, sourceFrame: sourceFrame)
        let slide = slideOffsetVector()
        let initialOrigin = CGPoint(x: finalOrigin.x + slide.x, y: finalOrigin.y + slide.y)
        let finalFrame = CGRect(origin: finalOrigin, size: windowSize)
        let initialFrame = CGRect(origin: initialOrigin, size: windowSize)

        window.contentView = NSHostingView(rootView: rootView)
        window.setFrame(initialFrame, display: false)
        window.alphaValue = 0
        window.orderFront(nil)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.animationDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(finalFrame, display: true)
            window.animator().alphaValue = 1
        }
    }

    func dismissCurrent() {
        guard let currentTileID else { return }
        dismiss(sourceTileID: currentTileID)
    }

    func dismiss(sourceTileID: String) {
        guard currentTileID == sourceTileID else { return }
        pendingDismissTask?.cancel()
        pendingDismissTask = nil
        removePinnedDismissMonitors()
        isPinned = false
        isPreviewHovered = false
        endDockVisibilityHoldIfNeeded()
        currentTileID = nil
        currentWidget = nil
        activeSourceTileID = nil

        guard let window, window.isVisible else {
            close()
            return
        }

        let currentFrame = window.frame
        let slide = slideOffsetVector()
        let targetFrame = currentFrame.offsetBy(dx: slide.x, dy: slide.y)

        dismissAnimationTask?.cancel()
        dismissAnimationTask = Task { @MainActor in
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = Self.animationDuration
                    context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    window.animator().setFrame(targetFrame, display: true)
                    window.animator().alphaValue = 0
                }, completionHandler: {
                    continuation.resume()
                })
            }
            if Task.isCancelled { return }
            guard self.currentTileID == nil else { return }
            self.close()
        }
    }

    func requestDismiss(sourceTileID: String) {
        guard currentTileID == sourceTileID else { return }
        guard !isPinned, !isPreviewHovered else { return }

        pendingDismissTask?.cancel()
        pendingDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            guard self.currentTileID == sourceTileID, !self.isPinned, !self.isPreviewHovered else { return }
            self.dismiss(sourceTileID: sourceTileID)
        }
    }

    private func setPreviewHovered(_ isHovered: Bool, sourceTileID: String) {
        guard currentTileID == sourceTileID else { return }
        isPreviewHovered = isHovered

        if isHovered {
            pendingDismissTask?.cancel()
            pendingDismissTask = nil
        } else if !isPinned {
            requestDismiss(sourceTileID: sourceTileID)
        }
    }

    private func installPinnedDismissMonitors() {
        removePinnedDismissMonitors()
        dismissMonitorsInstalledAt = ProcessInfo.processInfo.systemUptime

        let dismissIfOutside: () -> Void = { [weak self] in
            guard let self, let panel = self.window else { return }
            if !panel.frame.contains(NSEvent.mouseLocation) {
                DispatchQueue.main.async {
                    self.dismissCurrent()
                }
            }
        }

        localDismissMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            guard event.timestamp > self.dismissMonitorsInstalledAt else { return event }
            if event.window === self.heldMainWindow {
                return event
            }
            dismissIfOutside()
            return event
        }

        globalDismissMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, event.timestamp > self.dismissMonitorsInstalledAt else { return }
            dismissIfOutside()
        }

        escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            DispatchQueue.main.async { self?.dismissCurrent() }
            return nil
        }
    }

    private func removePinnedDismissMonitors() {
        if let localDismissMonitor {
            NSEvent.removeMonitor(localDismissMonitor)
            self.localDismissMonitor = nil
        }
        if let globalDismissMonitor {
            NSEvent.removeMonitor(globalDismissMonitor)
            self.globalDismissMonitor = nil
        }
        if let escapeKeyMonitor {
            NSEvent.removeMonitor(escapeKeyMonitor)
            self.escapeKeyMonitor = nil
        }
    }

    private func beginDockVisibilityHoldIfNeeded() {
        guard !isHoldingDockVisible else { return }
        guard let mainWindow = NSApp.windows.compactMap({ $0 as? MainWindow }).first else { return }

        mainWindow.beginInteraction()
        heldMainWindow = mainWindow
        isHoldingDockVisible = true
    }

    private func endDockVisibilityHoldIfNeeded() {
        guard isHoldingDockVisible else { return }

        heldMainWindow?.endInteraction()
        heldMainWindow = nil
        isHoldingDockVisible = false
    }

    private func frameOrigin(for size: CGSize, sourceFrame originalSourceFrame: CGRect) -> CGPoint {
        let sourceFrame = convertToScreen(originalSourceFrame)
        let dockChrome = heldMainWindow?.chromeScreenFrame() ?? sourceFrame
        let screen = NSScreen.screens.first { $0.visibleFrame.intersects(sourceFrame) } ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else {
            return CGPoint(x: sourceFrame.midX - size.width / 2, y: max(sourceFrame.maxY, dockChrome.maxY))
        }

        switch dockEdge {
        case .maxY:
            let proposedY = max(sourceFrame.maxY, dockChrome.maxY)
            let y = proposedY + size.height <= visibleFrame.maxY
                ? proposedY
                : max(visibleFrame.minY, min(sourceFrame.minY, dockChrome.minY) - size.height)
            let x = clamp(sourceFrame.midX - size.width / 2, lower: visibleFrame.minX, upper: visibleFrame.maxX - size.width)
            return CGPoint(x: x, y: y)
        case .minY:
            let proposedY = min(sourceFrame.minY, dockChrome.minY) - size.height
            let y = proposedY >= visibleFrame.minY ? proposedY : max(sourceFrame.maxY, dockChrome.maxY)
            let x = clamp(sourceFrame.midX - size.width / 2, lower: visibleFrame.minX, upper: visibleFrame.maxX - size.width)
            return CGPoint(x: x, y: y)
        case .maxX:
            let proposedX = max(sourceFrame.maxX, dockChrome.maxX)
            let x = proposedX + size.width <= visibleFrame.maxX
                ? proposedX
                : max(visibleFrame.minX, min(sourceFrame.minX, dockChrome.minX) - size.width)
            let y = clamp(sourceFrame.midY - size.height / 2, lower: visibleFrame.minY, upper: visibleFrame.maxY - size.height)
            return CGPoint(x: x, y: y)
        case .minX:
            let proposedX = min(sourceFrame.minX, dockChrome.minX) - size.width
            let x = proposedX >= visibleFrame.minX ? proposedX : max(sourceFrame.maxX, dockChrome.maxX)
            let y = clamp(sourceFrame.midY - size.height / 2, lower: visibleFrame.minY, upper: visibleFrame.maxY - size.height)
            return CGPoint(x: x, y: y)
        @unknown default:
            return CGPoint(x: sourceFrame.midX - size.width / 2, y: max(sourceFrame.maxY, dockChrome.maxY))
        }
    }

    private func clamp(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        min(max(value, lower), upper)
    }

    private func convertToScreen(_ frame: CGRect) -> CGRect {
        guard let dockFrame = NSApp.windows.compactMap({ $0 as? MainWindow }).first?.frame else {
            return frame
        }
        return CGRect(
            x: dockFrame.minX + frame.minX,
            y: dockFrame.maxY - frame.maxY,
            width: frame.width,
            height: frame.height
        )
    }

    private var dockEdge: NSRectEdge {
        let prefs = DockyPreferences.shared
        let settings = DockSettingsService.shared
        switch prefs.windowPosition.resolved(systemOrientation: settings.orientation) {
        case .top: return .minY
        case .bottom: return .maxY
        case .left: return .maxX
        case .right: return .minX
        }
    }

    private func slideOffsetVector() -> CGPoint {
        switch dockEdge {
        case .maxY: return CGPoint(x: 0, y: -Self.slideOffset)
        case .minY: return CGPoint(x: 0, y: Self.slideOffset)
        case .maxX: return CGPoint(x: -Self.slideOffset, y: 0)
        case .minX: return CGPoint(x: Self.slideOffset, y: 0)
        @unknown default: return CGPoint(x: 0, y: -Self.slideOffset)
        }
    }
}

private final class KeyableExpansionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
