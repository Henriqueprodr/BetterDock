//
//  DockFloatingPanel.swift
//  Docky
//
//  Small floating card anchored above the dock, used for drift nudges, the
//  held-notification digest and the Claude command bar.
//

import AppKit
import SwiftUI

final class DockFloatingPanel<Content: View>: NSPanel {
    private let hosting: NSHostingView<AnyView>
    private let acceptsKey: Bool

    init(acceptsKey: Bool, @ViewBuilder content: () -> Content) {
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

    /// Sizes to the content and sits centered just above the dock chrome.
    func presentAboveDock() {
        let size = hosting.fittingSize
        setContentSize(size)
        let dock = NSApp.windows.compactMap { $0 as? MainWindow }.first
        let chrome = dock?.chromeScreenFrame() ?? NSScreen.main.map { CGRect(x: $0.frame.midX, y: $0.visibleFrame.minY, width: 0, height: 0) } ?? .zero
        let screen = dock?.screen ?? NSScreen.main
        var origin = CGPoint(x: chrome.midX - size.width / 2, y: chrome.maxY + 12)
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            origin.y = min(origin.y, visible.maxY - size.height - 8)
        }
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

    func dismissAnimated() {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.orderOut(nil)
        })
    }
}
