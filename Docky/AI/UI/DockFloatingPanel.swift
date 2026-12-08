//
//  DockFloatingPanel.swift
//  Docky
//
//  Small floating card anchored above the dock, used for drift nudges, the
//  held-notification digest and the Claude command bar.
//

import AppKit
import SwiftUI

final class DockFloatingPanel: NSPanel {
    private let hosting: NSHostingView<AnyView>
    private let acceptsKey: Bool

    init<Content: View>(acceptsKey: Bool, @ViewBuilder content: () -> Content) {
        self.acceptsKey = acceptsKey
        hosting = NSHostingView(rootView: AnyView(EmptyView()))
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 120),
            styleMask: acceptsKey ? [.titled, .fullSizeContentView, .nonactivatingPanel] : [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        hosting.rootView = AnyView(
            content()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.12)))
                .padding(1)
        )
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        contentView = hosting
    }

    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }

    /// Sizes to the content and sits centered just inside the dock chrome:
    /// above a bottom dock, beside a left or right dock, below a top dock.
    func presentAboveDock() {
        let size = hosting.fittingSize
        setContentSize(size)
        let origin = DockAnchoredPlacement.origin(for: size)
        setFrameOrigin(origin)
        alphaValue = 0
        if acceptsKey {
            NSApp.activate(ignoringOtherApps: true)
            makeKeyAndOrderFront(nil)
        } else {
            orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            animator().alphaValue = 1
        }
    }

    /// Re-measures the content and keeps the card anchored to the dock.
    func refit() {
        let size = hosting.fittingSize
        setContentSize(size)
        setFrameOrigin(DockAnchoredPlacement.origin(for: size))
    }

    func dismissAnimated() {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.orderOut(nil)
        })
    }
}

/// Where a floating card sits relative to the dock chrome. The card always
/// lands on the screen-interior side of whichever edge the dock is on.
enum DockAnchoredPlacement {
    static let gap: CGFloat = 12
    static let screenInset: CGFloat = 8

    static func origin(for size: CGSize) -> CGPoint {
        let dock = NSApp.windows.compactMap { $0 as? MainWindow }.first
        let screen = dock?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let position = DockyPreferences.shared.windowPosition
            .resolved(systemOrientation: DockSettingsService.shared.orientation)
        let chrome = dock?.chromeScreenFrame() ?? fallbackChrome(in: screen, position: position)

        var origin: CGPoint
        switch position {
        case .bottom:
            origin = CGPoint(x: chrome.midX - size.width / 2, y: chrome.maxY + gap)
        case .top:
            origin = CGPoint(x: chrome.midX - size.width / 2, y: chrome.minY - gap - size.height)
        case .left:
            origin = CGPoint(x: chrome.maxX + gap, y: chrome.midY - size.height / 2)
        case .right:
            origin = CGPoint(x: chrome.minX - gap - size.width, y: chrome.midY - size.height / 2)
        }
        guard visible.width > 0 else { return origin }
        origin.x = min(max(origin.x, visible.minX + screenInset), visible.maxX - size.width - screenInset)
        origin.y = min(max(origin.y, visible.minY + screenInset), visible.maxY - size.height - screenInset)
        return origin
    }

    /// A zero-size rect on the dock's edge, used when the dock window isn't up.
    private static func fallbackChrome(in screen: NSScreen?, position: ResolvedDockWindowPosition) -> CGRect {
        guard let frame = screen?.visibleFrame else { return .zero }
        switch position {
        case .bottom: return CGRect(x: frame.midX, y: frame.minY, width: 0, height: 0)
        case .top: return CGRect(x: frame.midX, y: frame.maxY, width: 0, height: 0)
        case .left: return CGRect(x: frame.minX, y: frame.midY, width: 0, height: 0)
        case .right: return CGRect(x: frame.maxX, y: frame.midY, width: 0, height: 0)
        }
    }
}
