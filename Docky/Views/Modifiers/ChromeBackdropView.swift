//
//  ChromeBackdropView.swift
//  Docky
//
//  Behind-window blur for the dock chrome, confined to the chrome's exact
//  rounded shape. Upstream blurred the whole NSPanel with
//  `CGSSetWindowBackgroundBlurRadius`; the panel is larger than the visible
//  chrome (content insets, magnification headroom), so a square band of
//  blurred wallpaper showed around and under the dock. `NSVisualEffectView`
//  honours `maskImage`, so the blur stops exactly at the chrome's edge.
//

import AppKit
import SwiftUI

struct ChromeBackdropView: NSViewRepresentable {
    var cornerRadii: RectangleCornerRadii

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        view.isEmphasized = false
        view.maskImage = Self.maskImage(for: cornerRadii)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.maskImage = Self.maskImage(for: cornerRadii)
    }

    /// A stretchable rounded-rect mask: the corners are drawn once and the
    /// cap insets keep them from distorting as the chrome resizes.
    private static func maskImage(for radii: RectangleCornerRadii) -> NSImage {
        let left = max(radii.topLeading, radii.bottomLeading)
        let right = max(radii.topTrailing, radii.bottomTrailing)
        let top = max(radii.topLeading, radii.topTrailing)
        let bottom = max(radii.bottomLeading, radii.bottomTrailing)
        let size = NSSize(width: left + right + 1, height: top + bottom + 1)

        let image = NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath()
            let minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
            // AppKit is bottom-up: "top" corners sit at maxY.
            path.move(to: NSPoint(x: minX + radii.bottomLeading, y: minY))
            path.line(to: NSPoint(x: maxX - radii.bottomTrailing, y: minY))
            path.appendArc(withCenter: NSPoint(x: maxX - radii.bottomTrailing, y: minY + radii.bottomTrailing),
                           radius: radii.bottomTrailing, startAngle: 270, endAngle: 360)
            path.line(to: NSPoint(x: maxX, y: maxY - radii.topTrailing))
            path.appendArc(withCenter: NSPoint(x: maxX - radii.topTrailing, y: maxY - radii.topTrailing),
                           radius: radii.topTrailing, startAngle: 0, endAngle: 90)
            path.line(to: NSPoint(x: minX + radii.topLeading, y: maxY))
            path.appendArc(withCenter: NSPoint(x: minX + radii.topLeading, y: maxY - radii.topLeading),
                           radius: radii.topLeading, startAngle: 90, endAngle: 180)
            path.line(to: NSPoint(x: minX, y: minY + radii.bottomLeading))
            path.appendArc(withCenter: NSPoint(x: minX + radii.bottomLeading, y: minY + radii.bottomLeading),
                           radius: radii.bottomLeading, startAngle: 180, endAngle: 270)
            path.close()
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: top, left: left, bottom: bottom, right: right)
        image.resizingMode = .stretch
        return image
    }
}
