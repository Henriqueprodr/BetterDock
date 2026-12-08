//
//  MainWindow.swift
//  Docky
//
//  Created by Jose Quintero on 17/04/26.
//

import AppKit
import Combine
import OSLog
import SwiftUI

final class MainWindowContainerView: NSView {
    private let contentView = ClickThroughHostingView(rootView: MainWindowView())
    private var trackingArea: NSTrackingArea?
    private var topConstraint: NSLayoutConstraint!
    private var bottomConstraint: NSLayoutConstraint!
    private var leadingConstraint: NSLayoutConstraint!
    private var trailingConstraint: NSLayoutConstraint!
    private var pointerDisplayLink: CADisplayLink?
    private var lastPolledPointerLocation: NSPoint?
    private var lastPointerMoveTime: CFTimeInterval = 0
    private static let pointerRestDuration: CFTimeInterval = 0.5

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        contentView.translatesAutoresizingMaskIntoConstraints = false
        // The window frame is set explicitly by `MainWindow`. Without this,
        // a chrome grown by magnification raises the hosting view's minimum
        // size and Auto Layout stretches the window to fit it.
        contentView.sizingOptions = []
        addSubview(contentView)

        topConstraint = contentView.topAnchor.constraint(equalTo: topAnchor)
        bottomConstraint = bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        leadingConstraint = contentView.leadingAnchor.constraint(equalTo: leadingAnchor)
        trailingConstraint = trailingAnchor.constraint(equalTo: contentView.trailingAnchor)

        NSLayoutConstraint.activate([
            topConstraint, bottomConstraint, leadingConstraint, trailingConstraint
        ])

        applyContentInsets()
        observePreferencesForInsets()
    }

    /// Re-applies the per-edge content padding. Full-axis mode forces
    /// every edge to 0 so the chrome bleeds to the panel border; in
    /// fit-content mode each edge picks up its own theme/user override
    /// from `DockyPreferences`.
    private func applyContentInsets() {
        let prefs = DockyPreferences.shared
        let fullAxis = prefs.effectiveWindowAxisSizing == .fullAxis
        let top = fullAxis ? 0 : prefs.effectiveWindowContentInsetTop
        let leading = fullAxis ? 0 : prefs.effectiveWindowContentInsetLeading
        let bottom = fullAxis ? 0 : prefs.effectiveWindowContentInsetBottom
        let trailing = fullAxis ? 0 : prefs.effectiveWindowContentInsetTrailing
        topConstraint.constant = top
        bottomConstraint.constant = bottom
        leadingConstraint.constant = leading
        trailingConstraint.constant = trailing
    }

    /// Observation-framework wiring: every read inside the closure is
    /// tracked; the `onChange` callback fires once per change, then we
    /// re-register by recursing. Same pattern AppKit code elsewhere in
    /// the project uses to bridge from `@Observable` into NSView land.
    private func observePreferencesForInsets() {
        withObservationTracking {
            _ = DockyPreferences.shared.effectiveWindowAxisSizing
            _ = DockyPreferences.shared.effectiveWindowContentInsetTop
            _ = DockyPreferences.shared.effectiveWindowContentInsetLeading
            _ = DockyPreferences.shared.effectiveWindowContentInsetBottom
            _ = DockyPreferences.shared.effectiveWindowContentInsetTrailing
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.applyContentInsets()
                self.observePreferencesForInsets()
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        if let trackingArea {
            removeTrackingArea(trackingArea)
        }

        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        self.trackingArea = trackingArea
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        (window as? MainWindow)?.pointerDidEnterWindow(fromTrackingArea: true)
        forwardMagnificationPointer(atWindowPoint: event.locationInWindow)
        startPointerPolling()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        forwardMagnificationPointer(atWindowPoint: event.locationInWindow)
        startPointerPolling()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        stopPointerPolling()
        (window as? MainWindow)?.pointerDidExitWindow()
        DockMagnificationService.shared.clearPointer()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopPointerPolling()
        }
    }

    /// An inactive app gets far fewer mouse-moved events, with gaps of up to
    /// 200 ms, and the dock panel never activates Docky. So magnification also
    /// reads the pointer once per display frame. The poll stops while the
    /// pointer rests, and the next mouse-moved event starts it again.
    private func startPointerPolling() {
        guard pointerDisplayLink == nil, DockSettingsService.shared.magnification else { return }
        let link = displayLink(target: self, selector: #selector(pollPointer(_:)))
        // Not `.common`: the dock must hold still while a context menu tracks.
        link.add(to: .main, forMode: .default)
        pointerDisplayLink = link
        lastPolledPointerLocation = nil
    }

    private func stopPointerPolling() {
        pointerDisplayLink?.invalidate()
        pointerDisplayLink = nil
    }

    @objc private func pollPointer(_ link: CADisplayLink) {
        guard let window else {
            stopPointerPolling()
            return
        }
        let mouseLocation = NSEvent.mouseLocation
        if mouseLocation != lastPolledPointerLocation {
            lastPolledPointerLocation = mouseLocation
            lastPointerMoveTime = link.timestamp
        } else if link.timestamp - lastPointerMoveTime > Self.pointerRestDuration {
            stopPointerPolling()
            return
        }
        let pointInWindow = window.convertPoint(fromScreen: mouseLocation)
        // An inactive app can get the exit event late.
        guard isMousePoint(convert(pointInWindow, from: nil), in: bounds) else {
            stopPointerPolling()
            DockMagnificationService.shared.clearPointer()
            return
        }
        forwardMagnificationPointer(atWindowPoint: pointInWindow)
    }

    /// Pushes the live pointer position into the magnification service in
    /// the hosting view's top-left origin coordinate space, same as what
    /// SwiftUI sees via `GeometryProxy.frame(in: .global)`. Caller flips Y
    /// when the underlying NSHostingView isn't already flipped.
    ///
    /// We only forward when the cursor is within the chrome's cross-axis
    /// strip. The window is taller (or wider, for side docks) than the
    /// chrome to make room for magnified icons, so a window-wide tracking
    /// area would magnify tiles as soon as the pointer entered the empty
    /// headroom above the chrome, well before it ever touched a tile.
    private func forwardMagnificationPointer(atWindowPoint pointInWindow: NSPoint) {
        let inHosting = contentView.convert(pointInWindow, from: nil)
        let topLeft: CGPoint = contentView.isFlipped
            ? inHosting
            : CGPoint(x: inHosting.x, y: contentView.bounds.height - inHosting.y)
        guard cursorIsAtChromeFringe(topLeft, hostingSize: contentView.bounds.size) else {
            DockMagnificationService.shared.clearPointer()
            return
        }
        DockMagnificationService.shared.updatePointer(at: topLeft)
    }

    /// Cross-axis bounds check against the resting chrome. We don't gate
    /// on the along-axis (proximity to dock edge in that direction is the
    /// whole point of the cosine falloff), only the cross-axis fringe.
    private func cursorIsAtChromeFringe(_ point: CGPoint, hostingSize: CGSize) -> Bool {
        let chromeSize = DockLayoutService.shared.chromeSize
        guard chromeSize.width > 0, chromeSize.height > 0 else { return true }
        let position = DockyPreferences.shared.windowPosition
            .resolved(systemOrientation: DockSettingsService.shared.orientation)
        switch position {
        case .bottom:
            return point.y >= hostingSize.height - chromeSize.height
        case .top:
            return point.y <= chromeSize.height
        case .left:
            return point.x <= chromeSize.width
        case .right:
            return point.x >= hostingSize.width - chromeSize.width
        }
    }
}

/// NSPanel (not NSWindow) so the `.nonactivatingPanel` style mask actually
/// takes effect, that's the only way to keep clicks on the dock from
/// activating Docky as a foreground app, which would otherwise break
/// frontmost-tracked behaviors (cycle windows on tile click, hide-on-second-click).
final class MainWindow: NSPanel {
    /// We default to `false` so tile clicks don't bring Docky to the
    /// foreground (frontmost-tracked behaviors like cycle-on-click rely
    /// on the previously-frontmost app staying key). Embedded controls
    /// that need keyboard input, currently only the Search widget's
    /// 2x/3x text field, set `allowsKeyWindow` to `true` while focused
    /// so SwiftUI can route keystrokes into them, then flip it back off
    /// on resign.
    static var allowsKeyWindow: Bool = false
    override var canBecomeKey: Bool { Self.allowsKeyWindow }
    override var canBecomeMain: Bool { false }

    override var level: NSWindow.Level { get { .mainMenu } set {} }

    /// Posted with the dock window as `object` whenever autohide slides it
    /// on or off screen. Companion windows that follow the dock's frame use
    /// it to stop hit-testing while the dock is parked off screen.
    static let visibilityDidChangeNotification = Notification.Name("MainWindow.visibilityDidChange")

    /// False while autohide has the dock parked (or sliding) off screen.
    var isDockRevealed: Bool { visibilityState == .visible }

    private enum VisibilityState {
        case visible
        case hidden
    }

    private let backgroundBlurRadius = 10
    private let revealTriggerThickness: CGFloat = 1
    private let tileMutationAnimationDuration: TimeInterval = 0.18
    private let dockSettings = DockSettingsService.shared
    private let preferences = DockyPreferences.shared
    private let layout = DockLayoutService.shared
    private let tileStore = TileStore.shared
    private let editMode = DockEditModeService.shared
    private let minimumWidth: CGFloat = 120
    private var cancellables: Set<AnyCancellable> = []
    private var hideWorkItem: DispatchWorkItem?
    private var fullscreenRecheckWorkItem: DispatchWorkItem?
    private var fullscreenRevealWorkItem: DispatchWorkItem?
    private var pendingRevealConfirmation: DispatchWorkItem?
    /// How long a "the window Docky hid for is gone" reading must hold
    /// before the dock slides back in. Covers the transient state during a
    /// Space swipe.
    private let revealConfirmationDelay: TimeInterval = 0.4
    private var globalPointerMonitor: Any?
    private var localPointerMonitor: Any?
    private var globalDragRevealMonitor: Any?
    private var localDragRevealMonitor: Any?
    private var revealTriggerZone: CGRect = .zero
    private var isPointerInsideWindow = false
    private var activeInteractionCount = 0
    private var visibilityState: VisibilityState
    private var hasCompletedSetup = false
    private var hasResolvedInitialFrame = false
    private var lastPointerScreenFrame: CGRect?
    private var isFullscreenActiveOnTargetScreen = false
    private var isMaximizedActiveOnTargetScreen = false
    /// Reveal-on-edge only: the panel temporarily carries
    /// `.fullScreenAuxiliary` so it can appear on the current fullscreen
    /// Space. Cleared once it slides away again.
    private var isJoinedToFullscreenSpace = false
    private var leaveFullscreenSpaceWorkItem: DispatchWorkItem?
    private var earlyHideRestoreWorkItem: DispatchWorkItem?
    /// Transparent because the app being activated is fullscreen; the Space
    /// change that follows parks the dock (see `hideEarlyIfActivatingFullscreenApp`).
    private var isHiddenAheadOfFullscreen = false

    private static let fullscreenLog = Logger(subsystem: AppIdentity.logSubsystem, category: "Fullscreen")

    /// A `.canJoinAllSpaces` panel is drawn on fullscreen Spaces too, with
    /// or without `.fullScreenAuxiliary`, and it stays put while a Space
    /// switch slides the screen, so it shows over the incoming fullscreen
    /// app until Docky hides it. With a single desktop there is nothing to
    /// join all Spaces for: the panel lives on that desktop instead and
    /// slides away with it, like the macOS Dock. Reveal on Edge brings it
    /// onto a fullscreen Space on demand. With several desktops it stays on
    /// all of them and hides as early as it can.
    private(set) var followsActiveDesktop = false
    /// SkyLight's answer at the last Space change.
    private var activeSpaceIsDesktop = false
    /// Following the desktop: the panel was last put on a fullscreen Space
    /// (revealed there, or Docky launched there) rather than the desktop.
    private var panelIsOnFullscreenSpace = false

    /// Docky has to park itself to stay off a fullscreen Space: always for
    /// Reveal on Edge, and for Never Show when the panel is on every Space.
    /// Following the desktop, Never Show needs nothing unless the panel
    /// actually is on this Space (e.g. Docky launched there).
    private var fullscreenHidingActive: Bool {
        guard isFullscreenActiveOnTargetScreen else { return false }
        switch preferences.fullscreenBehavior {
        case .revealOnEdge: return true
        case .neverShow: return !followsActiveDesktop || panelIsOnFullscreenSpace
        case .alwaysShow: return false
        }
    }

    /// Following the desktop, a dock hidden only because a fullscreen Space
    /// is active keeps its frame: the panel isn't on that Space, so nothing
    /// shows, and it's already in place when you swipe back.
    private var keepsFrameOnDesktop: Bool {
        followsActiveDesktop
            && isFullscreenActiveOnTargetScreen
            && !isJoinedToFullscreenSpace
            && !panelIsOnFullscreenSpace
            // Away on a fullscreen Space, or just back on the desktop before
            // the fullscreen state catches up (no park-and-slide-in then).
            && (!isOnActiveSpace || activeSpaceIsDesktop)
            && !preferences.autohidesWindow
            && !(isMaximizedActiveOnTargetScreen && preferences.maximizedWindowBehavior == .hideDocky)
    }

    private var effectivelyAutohides: Bool {
        preferences.autohidesWindow
            || fullscreenHidingActive
            || (isMaximizedActiveOnTargetScreen && preferences.maximizedWindowBehavior == .hideDocky)
    }

    private var isContentOverlapActive: Bool {
        fullscreenHidingActive
            || (isMaximizedActiveOnTargetScreen && preferences.maximizedWindowBehavior == .hideDocky)
    }

    /// Window room added past the dock's resting frame along its axis, in
    /// top-left terms (leading is the top edge on a vertical dock and the
    /// left edge on a horizontal one).
    private var restFrameInsets: (leading: CGFloat, trailing: CGFloat, isVertical: Bool) = (0, 0, false)

    /// The window frame without the along-axis magnification room, i.e.
    /// where the dock itself sits.
    private var restFrame: CGRect {
        var f = frame
        let insets = restFrameInsets
        if insets.isVertical {
            f.origin.y += insets.trailing
            f.size.height = max(0, f.height - insets.leading - insets.trailing)
        } else {
            f.origin.x += insets.leading
            f.size.width = max(0, f.width - insets.leading - insets.trailing)
        }
        return f
    }

    /// The frame Docky claims for content reservation, or nil when Docky is
    /// hidden / off-screen / not currently rendering. Used by services that
    /// keep other apps' windows out of Docky's way. Only the chrome's depth
    /// counts, so the magnification headroom does not push windows away.
    var currentReservationFrame: CGRect? {
        guard visibilityState == .visible else { return nil }
        let frame = restFrame
        guard let chrome = chromeScreenFrame() else { return frame }
        // A window edge must not land on the chrome's border.
        let gap: CGFloat = 4
        switch DockyPreferences.shared.windowPosition.resolved(systemOrientation: DockSettingsService.shared.orientation) {
        case .bottom:
            return CGRect(x: frame.minX, y: chrome.minY, width: frame.width, height: chrome.height.rounded(.up) + gap)
        case .top:
            let depth = chrome.height.rounded(.up) + gap
            return CGRect(x: frame.minX, y: chrome.maxY - depth, width: frame.width, height: depth)
        case .left:
            return CGRect(x: chrome.minX, y: frame.minY, width: chrome.width.rounded(.up) + gap, height: frame.height)
        case .right:
            let depth = chrome.width.rounded(.up) + gap
            return CGRect(x: chrome.maxX - depth, y: frame.minY, width: depth, height: frame.height)
        }
    }

    /// Screen-coordinate rect of the visible chrome (the dock pill itself,
    /// not the magnification headroom around it). Built from `chromeSize`
    /// rather than crossing the SwiftUI/AppKit coord boundary, since the
    /// chrome is always centered along-axis within the window (in
    /// full-axis mode it just happens to span edge-to-edge), and pinned
    /// to the inward cross-axis edge with magnification headroom on the
    /// other side. Overlays that need to align to chrome edges read this.
    func chromeScreenFrame() -> CGRect? {
        let chromeSize = DockLayoutService.shared.chromeSize
        guard chromeSize.width > 0, chromeSize.height > 0 else { return nil }
        let position = DockyPreferences.shared.windowPosition
            .resolved(systemOrientation: DockSettingsService.shared.orientation)
        let f = restFrame
        let width = min(chromeSize.width, f.width)
        let height = min(chromeSize.height, f.height)
        switch position {
        case .bottom:
            return CGRect(x: f.midX - width / 2, y: f.minY, width: width, height: height)
        case .top:
            return CGRect(x: f.midX - width / 2, y: f.maxY - height, width: width, height: height)
        case .left:
            return CGRect(x: f.minX, y: f.midY - height / 2, width: width, height: height)
        case .right:
            return CGRect(x: f.maxX - width, y: f.midY - height / 2, width: width, height: height)
        }
    }

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        visibilityState = DockyPreferences.shared.autohidesWindow ? .hidden : .visible
        // Force `.nonactivatingPanel` regardless of what the XIB hands us so
        // tile clicks never bring Docky to the foreground. Other bits stay
        // intact (the XIB-supplied mask covers titled/resizable/etc.).
        super.init(
            contentRect: contentRect,
            styleMask: style.union(.nonactivatingPanel),
            backing: backingStoreType,
            defer: flag
        )
        performSetupIfNeeded()
    }

    override func awakeFromNib() {
        super.awakeFromNib()
        applyCurrentFrame(animated: false)
    }

    private func performSetupIfNeeded() {
        guard !hasCompletedSetup else { return }
        hasCompletedSetup = true

        backgroundColor = .clear
        isOpaque = false
        isMovableByWindowBackground = false
        alphaValue = 0
        // Magnification tracking lives on the content view's NSTrackingArea
        // (.mouseMoved + .activeAlways). Enabling mouseMoved on the window
        // itself ensures AppKit routes those events through the responder
        // chain even though this panel never becomes key.
        acceptsMouseMovedEvents = true
        applyCollectionBehavior()
        let launchedOnFullscreenSpace = targetScreen().flatMap(FullscreenSpaceProbe.currentSpaceIsFullscreen(on:))
        activeSpaceIsDesktop = launchedOnFullscreenSpace == false
        panelIsOnFullscreenSpace = launchedOnFullscreenSpace == true
        observeFrameInputs()
        observeScreenAndSpaceInputs()
        observeWindowPlacementInputs()
        observeVisibilityInputs()
        observeBackdropInputs()
        updatePointerScreenMonitoring()
        let initialOverlap = computeContentOverlapStateOnTargetScreen()
        isFullscreenActiveOnTargetScreen = initialOverlap.isFullscreen
        isMaximizedActiveOnTargetScreen = initialOverlap.isMaximized
        if isContentOverlapActive {
            visibilityState = shouldRemainVisible ? .visible : .hidden
        }
        // After the overlap state is known: launching hidden behind a
        // maximized or fullscreen window needs the reveal monitor even
        // with autohide off.
        updateRevealMonitoring()
    }

    deinit {
        fullscreenRecheckWorkItem?.cancel()
        fullscreenRevealWorkItem?.cancel()
        leaveFullscreenSpaceWorkItem?.cancel()
        if let globalPointerMonitor {
            NSEvent.removeMonitor(globalPointerMonitor)
        }
        if let localPointerMonitor {
            NSEvent.removeMonitor(localPointerMonitor)
        }
        if let globalDragRevealMonitor {
            NSEvent.removeMonitor(globalDragRevealMonitor)
        }
        if let localDragRevealMonitor {
            NSEvent.removeMonitor(localDragRevealMonitor)
        }
    }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if isFullscreenActiveOnTargetScreen {
            Self.fullscreenLog.debug("order(\(place.rawValue)) during fullscreen")
        }
        super.order(place, relativeTo: otherWin)
        applyBackgroundBlur()
    }

    /// Whole-window SkyLight blur is only used in the legacy backdrop
    /// mode; otherwise the chrome draws its own clipped blur and the
    /// window's radius is reset to 0 so no band of blur shows around it.
    private func applyBackgroundBlur() {
        guard windowNumber > 0 else { return }
        _ = CGSSetWindowBackgroundBlurRadius(
            CGSMainConnectionID(),
            windowNumber,
            preferences.windowBackdropStyle == .windowBlur ? backgroundBlurRadius : 0
        )
    }

    private func observeFrameInputs() {
        // DockyPreferences is now `@Observable` so we read its
        // properties through `observeChanges` (Observation framework
        // auto-tracks). DockSettingsService / DockDragService /
        // DockEditModeService are still ObservableObject; their
        // `@Published` projections are merged via Combine below.
        let layoutSignals: [AnyPublisher<Void, Never>] = [
            editMode.$paletteDrag.map { _ in () }.eraseToAnyPublisher(),
            // Edit mode brings back an empty section's trailing divider.
            editMode.$isActive.map { _ in () }.eraseToAnyPublisher(),
            editMode.$paletteDropDestination.map { _ in () }.eraseToAnyPublisher(),
            DockDragService.shared.$kind.map { _ in () }.eraseToAnyPublisher(),
            DockDragService.shared.$documentTargetTileID.map { _ in () }.eraseToAnyPublisher(),
            DockDragService.shared.$destinationIndex.map { _ in () }.eraseToAnyPublisher(),
            DockDragService.shared.$destinationSection.map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(layoutSignals)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyCurrentFrame(animated: true, duration: self?.tileMutationAnimationDuration) }
            .store(in: &cancellables)

        observeChanges { [weak self] in
            guard let self else { return }
            // Touch every preference and dock-setting that drives frame
            // layout. The Observation framework tracks these reads and
            // re-runs the closure on any change.
            _ = preferences.effectiveTileVerticalPadding
            _ = preferences.effectiveTileSpacing
            _ = preferences.overflowBehavior
            _ = preferences.effectiveWindowAxisSizing
            _ = preferences.windowPosition
            _ = preferences.windowDisplayTarget
            _ = dockSettings.orientation
            _ = dockSettings.tileSize
            _ = dockSettings.largeSize
            _ = dockSettings.magnification
            self.applyCurrentFrame(animated: true, duration: self.tileMutationAnimationDuration)
        }
        .store(in: &cancellables)

        tileStore.$tiles
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyCurrentFrame(animated: true, duration: self?.tileMutationAnimationDuration) }
            .store(in: &cancellables)

        editMode.$isActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isActive in
                guard let self else { return }
                if isActive {
                    self.hideWorkItem?.cancel()
                    self.setVisibility(.visible, animated: true)
                } else {
                    self.scheduleHideIfNeeded()
                }
            }
            .store(in: &cancellables)

        // Keep the dock visible while any drag is in flight (Finder→dock,
        // palette, or icon-out-of-folder). The cursor can briefly be outside
        // the dock window during the transit, so without this the dock would
        // start to auto-hide just as the user is moving the drag toward it.
        DockDragService.shared.$kind
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasDrag in
                guard let self else { return }
                if hasDrag {
                    self.hideWorkItem?.cancel()
                    self.setVisibility(.visible, animated: true)
                } else {
                    self.scheduleHideIfNeeded()
                }
            }
            .store(in: &cancellables)

    }

    private func observeScreenAndSpaceInputs() {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyCollectionBehavior()
                self?.applyCurrentFrame(animated: false)
                self?.updateFullscreenStateAndApply(animated: false)
            }
            .store(in: &cancellables)

        let workspaceCenter = NSWorkspace.shared.notificationCenter

        // Both are posted on the main thread. Handled inline rather than
        // hopped to the next main-queue turn: by then the other observers'
        // work (tiles, modes, the classifier) has run and the dock sat on
        // the fullscreen Space for a couple hundred milliseconds.
        workspaceCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                let isFullscreen = self.targetScreen().flatMap(FullscreenSpaceProbe.currentSpaceIsFullscreen(on:))
                self.activeSpaceIsDesktop = isFullscreen == false
                if self.isOnActiveSpace, let isFullscreen {
                    self.panelIsOnFullscreenSpace = isFullscreen
                }
                Self.fullscreenLog.debug("space changed: fullscreen=\(String(describing: isFullscreen), privacy: .public) onActiveSpace=\(self.isOnActiveSpace) visible=\(self.isVisible) state=\(String(describing: self.visibilityState), privacy: .public)")
                // Desk count may have changed (a desktop added in Mission Control).
                self.applyCollectionBehavior()
                if isFullscreen == false {
                    self.leaveFullscreenSpaceNow()
                }
                self.followActiveDesktopIfNeeded(spaceIsFullscreen: isFullscreen)
                self.applyCurrentFrame(animated: false)
                // Entering fullscreen hides immediately (no slide); leaving
                // it animates the dock back in.
                self.updateFullscreenStateAndApply(animated: true)
                // The space change fires during the fullscreen exit animation
                // while the fullscreen window is still on-screen. Re-check once
                // the animation has had time to complete.
                self.scheduleFullscreenRecheck()
            }
            .store(in: &cancellables)

        workspaceCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] note in
                guard let self else { return }
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self.hideEarlyIfActivatingFullscreenApp(app)
                self.updateFullscreenStateAndApply(animated: true)
                self.scheduleFullscreenRecheck()
            }
            .store(in: &cancellables)
    }

    /// On every Space at once, the panel is drawn over the slide into a
    /// fullscreen Space. Activation (a dock click, ⌘-Tab) is posted as the
    /// slide starts, well before the Space changes, so if the app being
    /// activated is showing a fullscreen window on this screen, go
    /// transparent right away. The Space change then parks it as usual.
    private func hideEarlyIfActivatingFullscreenApp(_ app: NSRunningApplication?) {
        guard !followsActiveDesktop,
              preferences.fullscreenBehavior != .alwaysShow,
              visibilityState == .visible,
              !isFullscreenActiveOnTargetScreen,
              let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let screen = targetScreen(),
              Self.focusedWindowIsFullscreen(pid: app.processIdentifier, on: screen)
        else { return }
        Self.fullscreenLog.debug("hiding early for fullscreen \(app.localizedName ?? "?", privacy: .public)")
        isHiddenAheadOfFullscreen = true
        alphaValue = 0
        // If no fullscreen Space follows (the app left fullscreen in the
        // meantime), come back.
        earlyHideRestoreWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.isHiddenAheadOfFullscreen else { return }
            self.isHiddenAheadOfFullscreen = false
            self.alphaValue = self.targetAlpha(forFrame: self.frame)
        }
        earlyHideRestoreWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: workItem)
    }

    private static func focusedWindowIsFullscreen(pid: pid_t, on screen: NSScreen) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var windowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &windowValue) == .success,
              let windowValue, CFGetTypeID(windowValue) == AXUIElementGetTypeID()
        else { return false }
        let window = windowValue as! AXUIElement

        var fullscreenValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fullscreenValue) == .success,
              (fullscreenValue as? Bool) == true
        else { return false }

        // AX positions are top-left based, from the primary display's top.
        var positionValue: CFTypeRef?
        var position = CGPoint.zero
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              let positionValue, CFGetTypeID(positionValue) == AXValueGetTypeID(),
              AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              let primaryHeight = NSScreen.screens.first?.frame.height
        else { return true }
        let point = CGPoint(x: position.x + 1, y: primaryHeight - position.y - 1)
        return screen.frame.contains(point)
    }

    private func observeWindowPlacementInputs() {
        observeChanges { [weak self] in
            _ = DockyPreferences.shared.windowSpaceBehavior
            self?.applyCollectionBehavior()
        }
        .store(in: &cancellables)

        observeChanges { [weak self] in
            _ = DockyPreferences.shared.windowDisplayTarget
            self?.lastPointerScreenFrame = nil
            self?.updatePointerScreenMonitoring()
            self?.updateFullscreenStateAndApply(animated: true)
        }
        .store(in: &cancellables)

        PermissionsService.shared.$accessibility
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.lastPointerScreenFrame = nil
                self?.updatePointerScreenMonitoring()
            }
            .store(in: &cancellables)

        // App-level activate/space changes don't fire when a window in the
        // foreground app gets maximized or fullscreened, so piggy-back on the
        // registry's AX resize/move signal. Debounce so a drag-resize doesn't
        // hammer the overlap recomputation.
        WindowRegistry.shared.$windows
            .debounce(for: .milliseconds(80), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateFullscreenStateAndApply(animated: true)
            }
            .store(in: &cancellables)
    }

    private func observeBackdropInputs() {
        observeChanges { [weak self] in
            _ = DockyPreferences.shared.windowBackdropStyle
            self?.applyBackgroundBlur()
        }
        .store(in: &cancellables)
    }

    private func observeVisibilityInputs() {
        observeChanges { [weak self] in
            _ = DockyPreferences.shared.autohidesWindow
            self?.applyEffectiveVisibility(animated: true)
        }
        .store(in: &cancellables)

        observeChanges { [weak self] in
            _ = DockyPreferences.shared.maximizedWindowBehavior
            _ = DockyPreferences.shared.hidesDuringFullscreen
            _ = DockyPreferences.shared.fullscreenBehavior
            self?.applyCollectionBehavior()
            self?.updateFullscreenStateAndApply(animated: true)
        }
        .store(in: &cancellables)
    }

    private func applyCollectionBehavior() {
        let follows = preferences.windowSpaceBehavior == .allSpaces
            && preferences.fullscreenBehavior != .alwaysShow
            && targetScreen().flatMap(FullscreenSpaceProbe.desktopCount(on:)) == 1
        let followingChanged = follows != followsActiveDesktop
        followsActiveDesktop = follows

        let joinsFullscreenSpaces: Bool
        switch preferences.fullscreenBehavior {
        case .alwaysShow: joinsFullscreenSpaces = true
        case .neverShow: joinsFullscreenSpaces = false
        case .revealOnEdge: joinsFullscreenSpaces = isJoinedToFullscreenSpace
        }
        if follows {
            // Lives on one Space and moves to the active one when ordered
            // front (see `followActiveDesktopIfNeeded`).
            var behavior = DockWindowSpaceBehavior.activeSpace.collectionBehavior(includesFullScreenAuxiliary: false)
            if joinsFullscreenSpaces { behavior.insert(.fullScreenAuxiliary) }
            collectionBehavior = behavior
        } else {
            collectionBehavior = preferences.windowSpaceBehavior.collectionBehavior(
                includesFullScreenAuxiliary: joinsFullscreenSpaces
            )
        }

        if followingChanged {
            Self.fullscreenLog.debug("follows active desktop: \(follows)")
            if hasResolvedInitialFrame {
                if follows, isVisible {
                    orderFrontRegardless()
                    panelIsOnFullscreenSpace = !activeSpaceIsDesktop
                }
                // Kept frames depend on this; re-place without a slide.
                applyCurrentFrame(animated: false)
            }
        }
    }

    /// Following the desktop, the panel stays on the Space it was last
    /// ordered onto. Back on a desktop, bring it over (from the fullscreen
    /// Space it was revealed on, or from wherever Docky launched).
    private func followActiveDesktopIfNeeded(spaceIsFullscreen: Bool?) {
        guard followsActiveDesktop, spaceIsFullscreen == false, isVisible, !isOnActiveSpace else { return }
        Self.fullscreenLog.debug("moving panel to the active desktop")
        orderFrontRegardless()
        panelIsOnFullscreenSpace = false
    }

    /// Reveal-on-edge: put the panel onto the current fullscreen Space just
    /// before it slides in. Following the desktop, that also moves it here,
    /// parked off the edge first so it slides in rather than popping up.
    private func joinFullscreenSpaceIfNeeded() {
        leaveFullscreenSpaceWorkItem?.cancel()
        leaveFullscreenSpaceWorkItem = nil
        guard preferences.fullscreenBehavior == .revealOnEdge,
              isFullscreenActiveOnTargetScreen,
              let screen = targetScreen(),
              FullscreenSpaceProbe.currentSpaceIsFullscreen(on: screen) != false
        else { return }
        let needsMove = followsActiveDesktop && !isOnActiveSpace
        guard !isJoinedToFullscreenSpace || needsMove else { return }
        isJoinedToFullscreenSpace = true
        if needsMove {
            // Still `.hidden` here, and joined, so this parks it.
            applyCurrentFrame(animated: false)
        }
        applyCollectionBehavior()
        orderFrontRegardless()
        if followsActiveDesktop { panelIsOnFullscreenSpace = true }
        Self.fullscreenLog.debug("joined fullscreen Space (moved: \(needsMove))")
    }

    /// Leaves the fullscreen Space at once (no work item) when the active
    /// Space is a desktop, so the panel can't carry `.fullScreenAuxiliary`
    /// into the next fullscreen Space.
    private func leaveFullscreenSpaceNow() {
        leaveFullscreenSpaceWorkItem?.cancel()
        leaveFullscreenSpaceWorkItem = nil
        guard isJoinedToFullscreenSpace else { return }
        isJoinedToFullscreenSpace = false
        applyCollectionBehavior()
        Self.fullscreenLog.debug("left fullscreen Space")
    }

    private func scheduleLeaveFullscreenSpace(immediately: Bool = false) {
        leaveFullscreenSpaceWorkItem?.cancel()
        guard isJoinedToFullscreenSpace else { return }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.visibilityState == .hidden || !self.isFullscreenActiveOnTargetScreen else { return }
            self.isJoinedToFullscreenSpace = false
            self.applyCollectionBehavior()
        }
        leaveFullscreenSpaceWorkItem = workItem
        // Wait for the slide-out to finish so the panel doesn't vanish mid-animation.
        let delay = immediately ? 0 : autohideAnimationDuration + 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func updatePointerScreenMonitoring() {
        if let globalPointerMonitor {
            NSEvent.removeMonitor(globalPointerMonitor)
            self.globalPointerMonitor = nil
        }
        if let localPointerMonitor {
            NSEvent.removeMonitor(localPointerMonitor)
            self.localPointerMonitor = nil
        }

        guard preferences.windowDisplayTarget == .displayContainingPointer else { return }

        let pointerEvents: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        if PermissionsService.shared.accessibility == .granted {
            globalPointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: pointerEvents) { [weak self] _ in
                self?.handlePointerScreenChangeIfNeeded()
            }
        }
        localPointerMonitor = NSEvent.addLocalMonitorForEvents(matching: pointerEvents) { [weak self] event in
            self?.handlePointerScreenChangeIfNeeded()
            return event
        }
    }

    /// A hidden panel sits off-screen, where its tracking area can't fire, so
    /// the reveal runs off monitored pointer movement instead. When autohide
    /// is inactive the panel is always visible and `syncPointerPresence`
    /// early-returns, so a global `.mouseMoved` monitor would wake Docky on
    /// every system-wide pointer move for nothing — only keep it installed
    /// while autohide can actually hide us. Re-synced from
    /// `applyEffectiveVisibility` whenever that condition changes.
    private func updateRevealMonitoring() {
        let shouldMonitor = effectivelyAutohides
        let isMonitoring = globalDragRevealMonitor != nil || localDragRevealMonitor != nil
        guard shouldMonitor != isMonitoring else { return }

        if let globalDragRevealMonitor {
            NSEvent.removeMonitor(globalDragRevealMonitor)
            self.globalDragRevealMonitor = nil
        }
        if let localDragRevealMonitor {
            NSEvent.removeMonitor(localDragRevealMonitor)
            self.localDragRevealMonitor = nil
        }

        guard shouldMonitor else { return }

        let revealEvents: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        ]
        globalDragRevealMonitor = NSEvent.addGlobalMonitorForEvents(matching: revealEvents) { [weak self] _ in
            self?.syncPointerPresence()
        }
        localDragRevealMonitor = NSEvent.addLocalMonitorForEvents(matching: revealEvents) { [weak self] event in
            self?.syncPointerPresence()
            return event
        }
    }

    private func handlePointerScreenChangeIfNeeded() {
        guard preferences.windowDisplayTarget == .displayContainingPointer else { return }
        let nextScreenFrame = targetScreen()?.frame
        guard nextScreenFrame != lastPointerScreenFrame else { return }
        lastPointerScreenFrame = nextScreenFrame
        DispatchQueue.main.async { [weak self] in
            self?.applyCurrentFrame(animated: false)
            self?.updateFullscreenStateAndApply(animated: true)
        }
    }

    func pointerDidEnterWindow(fromTrackingArea: Bool = false) {
        // While hidden, only the screen-edge trigger may reveal the dock,
        // like the macOS Dock. The tracking area also fires when the
        // sliding panel passes under a still cursor near the edge; that
        // must not count as reaching the edge.
        if fromTrackingArea,
           effectivelyAutohides,
           !pointerIsOverDock(NSEvent.mouseLocation) {
            return
        }

        isPointerInsideWindow = true
        hideWorkItem?.cancel()

        guard effectivelyAutohides else { return }

        if shouldDwellBeforeReveal {
            scheduleFullscreenReveal()
            return
        }

        setVisibility(.visible, animated: true)
    }

    func pointerDidExitWindow() {
        isPointerInsideWindow = false
        fullscreenRevealWorkItem?.cancel()
        fullscreenRevealWorkItem = nil
        scheduleHideIfNeeded()
    }

    private var shouldDwellBeforeReveal: Bool {
        isContentOverlapActive
            && visibilityState == .hidden
            && preferences.fullscreenRevealDelay > 0
    }

    private func scheduleFullscreenReveal() {
        fullscreenRevealWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self,
                  self.isPointerInsideWindow,
                  self.effectivelyAutohides
            else { return }
            self.setVisibility(.visible, animated: true)
        }
        fullscreenRevealWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + preferences.fullscreenRevealDelay, execute: workItem)
    }

    private func syncPointerPresence() {
        guard effectivelyAutohides else { return }

        let containsPointer = pointerIsOverDock(NSEvent.mouseLocation)
        if containsPointer, !isPointerInsideWindow {
            pointerDidEnterWindow()
        } else if !containsPointer, isPointerInsideWindow {
            pointerDidExitWindow()
        }
    }

    /// Where the pointer counts as being "on" the dock for autohide.
    ///
    /// Hidden (including mid-slide): only the edge trigger, so a cursor that
    /// drifts back toward the edge while the panel slides away doesn't pull
    /// it straight back up. Visible: the window, but only as far along the
    /// edge as the dock itself reaches. A horizontal window spans the whole
    /// screen width, and its transparent sides shouldn't keep the dock up.
    private func pointerIsOverDock(_ location: CGPoint) -> Bool {
        if revealTriggerZone.contains(location) {
            return true
        }
        guard visibilityState == .visible else { return false }

        var region = frame
        if revealTriggerZone.width > 0, revealTriggerZone.height > 0 {
            let position = preferences.windowPosition.resolved(systemOrientation: dockSettings.orientation)
            if position.isVertical {
                region.origin.y = revealTriggerZone.minY
                region.size.height = revealTriggerZone.height
            } else {
                region.origin.x = revealTriggerZone.minX
                region.size.width = revealTriggerZone.width
            }
        }
        return region.contains(location)
    }

    func beginInteraction() {
        activeInteractionCount += 1
        hideWorkItem?.cancel()

        guard effectivelyAutohides else { return }
        setVisibility(.visible, animated: true)
    }

    func endInteraction() {
        activeInteractionCount = max(0, activeInteractionCount - 1)
        scheduleHideIfNeeded()
    }

    private func applyEffectiveVisibility(animated: Bool) {
        hideWorkItem?.cancel()
        // `effectivelyAutohides` may have just flipped (autohide pref,
        // fullscreen, or maximized state) — keep the reveal monitor in sync.
        updateRevealMonitoring()

        if effectivelyAutohides {
            let nextState: VisibilityState = shouldRemainVisible ? .visible : .hidden
            setVisibility(nextState, animated: animated)
            return
        }

        setVisibility(.visible, animated: animated)
    }

    private func scheduleHideIfNeeded() {
        hideWorkItem?.cancel()

        guard effectivelyAutohides, !shouldRemainVisible else { return }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, !self.shouldRemainVisible else { return }
            self.setVisibility(.hidden, animated: true)
        }
        hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + preferences.autohideWindowDelay, execute: workItem)
    }

    private var shouldRemainVisible: Bool {
        isPointerInsideWindow || activeInteractionCount > 0 || editMode.isActive || DockDragService.shared.kind != nil
    }

    private func setVisibility(_ state: VisibilityState, animated: Bool) {
        if state == .visible {
            fullscreenRevealWorkItem?.cancel()
            fullscreenRevealWorkItem = nil
        }

        // Re-requesting the current state must not touch the frame. During a
        // reveal the panel slides under the cursor, the content view's
        // tracking area fires `mouseEntered`, and `pointerDidEnterWindow`
        // asks for `.visible` again while the slide is still in flight. A
        // non-animated `setFrame` here would snap the panel fully on screen,
        // after which the still-running animator reapplies its interpolated
        // (near-hidden) frame and finishes the slide, producing a visible
        // show / hide / show flicker. Layout-input changes already re-apply
        // the frame through their own observers, so nothing is lost by
        // returning early.
        guard visibilityState != state else { return }
        // Never Show: parked on this fullscreen Space, nothing reveals it.
        if state == .visible, fullscreenHidingActive, preferences.fullscreenBehavior == .neverShow {
            return
        }

        if state == .visible, fullscreenHidingActive {
            joinFullscreenSpaceIfNeeded()
        }
        visibilityState = state
        if isHiddenAheadOfFullscreen {
            isHiddenAheadOfFullscreen = false
            earlyHideRestoreWorkItem?.cancel()
            earlyHideRestoreWorkItem = nil
        }
        Self.fullscreenLog.debug("visibility -> \(String(describing: state), privacy: .public) animated=\(animated) fullscreen=\(self.isFullscreenActiveOnTargetScreen) joined=\(self.isJoinedToFullscreenSpace) keepsFrame=\(self.keepsFrameOnDesktop)")
        applyCurrentFrame(animated: animated)
        NotificationCenter.default.post(name: Self.visibilityDidChangeNotification, object: self)
        if state == .hidden, isJoinedToFullscreenSpace {
            scheduleLeaveFullscreenSpace(immediately: !animated)
        }
    }

    private func applyCurrentFrame(animated: Bool) {
        applyCurrentFrame(animated: animated, duration: nil)
    }

    private func applyCurrentFrame(animated: Bool, duration: TimeInterval?) {
        let resolvedScreen = targetScreen() ?? screen ?? NSScreen.main
        let screenBounds = resolvedScreen?.frame ?? .zero
        lastPointerScreenFrame = screenBounds
        // Vertical full-axis used to span `screen.frame` and slipped
        // behind the menu bar (and the system Dock, when shown). Use
        // `visibleFrame` for vertical positions so axis length and
        // origin centering are computed against the same clamped
        // rect — the dock then sits exactly between the menu bar
        // and the system Dock without any per-edge offset math.
        // Horizontal positions stay anchored to `screen.frame` so a
        // top dock keeps anchoring to the top edge, etc.
        let visibleBounds = resolvedScreen?.visibleFrame ?? screenBounds
        // Window-frame math needs the *total* horizontal and vertical
        // padding the chrome view leaves around itself inside the panel.
        // Per-edge insets live in `DockyPreferences`; full-axis mode
        // forces them to zero in `MainWindowContainerView` and we
        // mirror that here so the panel sizing stays in sync.
        let fullAxis = preferences.effectiveWindowAxisSizing == .fullAxis
        let horizontalContentPadding: CGFloat = fullAxis ? 0
            : preferences.effectiveWindowContentInsetLeading + preferences.effectiveWindowContentInsetTrailing
        let verticalContentPadding: CGFloat = fullAxis ? 0
            : preferences.effectiveWindowContentInsetTop + preferences.effectiveWindowContentInsetBottom
        let position = preferences.windowPosition.resolved(systemOrientation: dockSettings.orientation)
        let baseTileSize = dockSettings.displayTileSize
        let baseTileHeight = baseTileSize + preferences.effectiveTileVerticalPadding * 2
        let externalAppDropPreview: AppTile? = {
            if case let .app(_, tile) = DockDragService.shared.kind { return tile }
            return nil
        }()
        let externalFolderDropPreview: FolderTile? = {
            // Only grow the chrome when there's an actual placement: cursor in the
            // trailing drop region with a resolved insertion index. Open-with mode
            // (over an app tile) and idle hovering both leave chrome unchanged.
            guard DockDragService.shared.documentTargetTileID == nil,
                  DockDragService.shared.destinationSection == .trailing,
                  DockDragService.shared.destinationIndex != nil,
                  case let .folder(_, tile) = DockDragService.shared.kind else {
                return nil
            }
            return tile
        }()
        let sizingTiles = TileContainerView.previewedTiles(
            from: tileStore.tiles,
            paletteDrag: editMode.paletteDrag,
            paletteDropDestination: editMode.paletteDropDestination,
            externalAppDropPreview: externalAppDropPreview,
            externalFolderDropPreview: externalFolderDropPreview,
            keepsEmptyTrailingDivider: TileContainerView.keepsEmptyTrailingDivider(
                editModeActive: editMode.isActive,
                isDragging: DockDragService.shared.kind != nil || editMode.paletteDrag != nil
            )
        )
        let naturalContentSize = TileContainerView.contentSize(
            tiles: sizingTiles,
            tileSize: baseTileSize,
            tileHeight: baseTileHeight,
            tileSpacing: preferences.effectiveTileSpacing,
            position: position
        )
        let alongAxisContentPadding = position.isVertical ? verticalContentPadding : horizontalContentPadding
        let layoutBounds = position.isVertical ? visibleBounds : screenBounds
        let unreservedAvailableAxisLength = max(
            0,
            axisLength(of: layoutBounds.size, position: position) - alongAxisContentPadding
        )
        let contentAvailableAxisLength = max(
            0,
            unreservedAvailableAxisLength
                - (shouldReserveStatusBarLength(
                    for: naturalContentSize,
                    availableAxisLength: unreservedAvailableAxisLength,
                    position: position
                ) ? reservedStatusBarLength : 0)
        )
        let availableAxisLength = preferences.effectiveWindowAxisSizing == .fullAxis
            ? unreservedAvailableAxisLength
            : contentAvailableAxisLength
        let compactsWidgetsForOverflow = shouldCompactWidgetsForOverflow(
            contentSize: naturalContentSize,
            availableAxisLength: availableAxisLength,
            position: position
        )
        let baseContentSize = TileContainerView.contentSize(
            tiles: sizingTiles,
            tileSize: baseTileSize,
            tileHeight: baseTileHeight,
            tileSpacing: preferences.effectiveTileSpacing,
            position: position,
            compactWidgets: compactsWidgetsForOverflow
        )
        let contentScale = overflowContentScale(
            for: baseContentSize,
            availableAxisLength: availableAxisLength,
            position: position
        )
        layout.setContentScale(contentScale)
        layout.setCompactsWidgetsForOverflow(compactsWidgetsForOverflow)

        let scaledTileSize = baseTileSize * contentScale
        let scaledTileHeight = scaledTileSize + (preferences.effectiveTileVerticalPadding * contentScale * 2)
        let scaledTileSpacing = preferences.effectiveTileSpacing * contentScale
        let displayedContentSize = TileContainerView.contentSize(
            tiles: sizingTiles,
            tileSize: scaledTileSize,
            tileHeight: scaledTileHeight,
            tileSpacing: scaledTileSpacing,
            position: position,
            compactWidgets: compactsWidgetsForOverflow,
            edgePadding: TileContainerView.edgePadding * contentScale
        )
        let displayedChromeAxisLength = preferences.effectiveWindowAxisSizing == .fullAxis
            ? availableAxisLength
            : min(axisLength(of: displayedContentSize, position: position), availableAxisLength)
        layout.setChromeSize(displayedChromeSize(
            for: displayedContentSize,
            displayedAxisLength: displayedChromeAxisLength,
            position: position
        ))
        // Keep the chrome stretched across the current dock axis even when the
        // tile layout itself remains content-sized.
        let displayedAxisLength = availableAxisLength
        // Magnified icons render beyond the chrome's natural cross-axis
        // extent. We grow only the window, not the chrome rect, so the
        // chrome itself keeps its resting shape and the icons spill into
        // the headroom above (or beside, on a vertical dock) it. Peak
        // size is the UNscaled `largeSize` even when overflow has shrunk
        // the resting tiles, so headroom is measured from the scaled
        // chrome height up to that fixed peak.
        let scaledBaseTileSize = dockSettings.tileSize * contentScale
        let magnificationHeadroom: CGFloat = (
            dockSettings.magnification && dockSettings.largeSize > scaledBaseTileSize
        )
            ? dockSettings.largeSize - scaledBaseTileSize
            : 0
        let windowContentSize: CGSize = {
            guard magnificationHeadroom > 0 else { return displayedContentSize }
            return position.isVertical
                ? CGSize(width: displayedContentSize.width + magnificationHeadroom, height: displayedContentSize.height)
                : CGSize(width: displayedContentSize.width, height: displayedContentSize.height + magnificationHeadroom)
        }()
        let width = displayedWindowWidth(
            for: windowContentSize,
            displayedAxisLength: displayedAxisLength,
            availableAxisLength: availableAxisLength,
            horizontalContentPadding: horizontalContentPadding,
            position: position
        )
        let height = displayedWindowHeight(
            for: windowContentSize,
            displayedAxisLength: displayedAxisLength,
            verticalContentPadding: verticalContentPadding,
            position: position
        )
        let size = CGSize(width: width, height: height)
        let origin = frameOrigin(
            in: layoutBounds,
            size: size,
            position: position,
            visibilityState: keepsFrameOnDesktop ? .visible : visibilityState
        )

        let restFrame = CGRect(origin: origin, size: size)
        revealTriggerZone = makeRevealTriggerZone(
            in: layoutBounds,
            frame: restFrame,
            chromeAxisLength: displayedChromeAxisLength,
            position: position
        )

        // The window can stop short of the screen edge along the dock's
        // axis: a vertical window is only as long as the dock, and a
        // horizontal one gives up `reservedStatusBarLength` once the dock
        // overflows. Magnified icons near the ends would then be cut off by
        // the window. Stretch the window to the whole edge and let the view
        // pad itself back to the resting spot.
        let extendsAlongAxis = magnificationHeadroom > 0 && !fullAxis
        let frame: CGRect
        if !extendsAlongAxis {
            frame = restFrame
        } else if position.isVertical {
            frame = CGRect(x: restFrame.minX, y: layoutBounds.minY, width: restFrame.width, height: layoutBounds.height)
        } else {
            frame = CGRect(x: layoutBounds.minX, y: restFrame.minY, width: layoutBounds.width, height: restFrame.height)
        }
        // Top-left origin, like the SwiftUI view that applies them.
        restFrameInsets = position.isVertical
            ? (
                leading: max(0, frame.maxY - restFrame.maxY),
                trailing: max(0, restFrame.minY - frame.minY),
                isVertical: true
            )
            : (
                leading: max(0, restFrame.minX - frame.minX),
                trailing: max(0, frame.maxX - restFrame.maxX),
                isVertical: false
            )
        DockLayoutService.shared.setAlongAxisInsets(
            leading: restFrameInsets.leading,
            trailing: restFrameInsets.trailing
        )
        applyFrame(frame, animated: animated, duration: duration)
    }

    private func applyFrame(_ frame: CGRect, animated: Bool, duration: TimeInterval?) {
        let shouldAnimate = animated && hasResolvedInitialFrame
        let targetAlpha = targetAlpha(forFrame: frame)

        guard shouldAnimate else {
            if hasResolvedInitialFrame {
                // A plain setFrame doesn't stop a slide the animator is
                // still running: it carries on from its interpolated frame
                // (the dock snapped off screen, then slid back into view and
                // out again). A zero-length animation replaces it.
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    animator().setFrame(frame, display: true)
                    animator().alphaValue = targetAlpha
                }
            }
            setFrame(frame, display: true, animate: false)
            revealAfterInitialFrameIfNeeded()
            if hasResolvedInitialFrame { alphaValue = targetAlpha }
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration ?? autohideAnimationDuration
            // Explicit durations are layout changes (tiles added/removed),
            // which keep the neutral curve; the autohide slide uses the
            // user's reveal curve.
            context.timingFunction = duration == nil
                ? preferences.revealCurve.timingFunction
                : CAMediaTimingFunction(name: .easeInEaseOut)
            animator().setFrame(frame, display: true)
            if alphaValue != targetAlpha {
                animator().alphaValue = targetAlpha
            }
        }
    }

    /// A hidden panel parks just past its screen's edge. When another
    /// display is arranged on that side, the parked panel would show up on
    /// it (#47), so it fades out as it slides away instead.
    private func targetAlpha(forFrame frame: CGRect) -> CGFloat {
        if isHiddenAheadOfFullscreen { return 0 }
        guard visibilityState == .hidden else { return 1 }
        let home = targetScreen()?.frame
        let landsOnOtherDisplay = NSScreen.screens.contains { screen in
            screen.frame != home && screen.frame.intersects(frame)
        }
        return landsOnOtherDisplay ? 0 : 1
    }

    private func revealAfterInitialFrameIfNeeded() {
        guard !hasResolvedInitialFrame else { return }
        hasResolvedInitialFrame = true
        alphaValue = targetAlpha(forFrame: frame)
    }

    private var autohideAnimationDuration: TimeInterval {
        min(max(0, preferences.autohideAnimationDuration), 1)
    }

    private func overflowContentScale(
        for contentSize: CGSize,
        availableAxisLength: CGFloat,
        position: ResolvedDockWindowPosition
    ) -> CGFloat {
        guard preferences.overflowBehavior == .rescale, availableAxisLength > 0 else {
            return 1
        }

        let contentAxisLength = axisLength(of: contentSize, position: position)
        guard contentAxisLength > 0 else { return 1 }
        return min(1, availableAxisLength / contentAxisLength)
    }

    private func shouldCompactWidgetsForOverflow(
        contentSize: CGSize,
        availableAxisLength: CGFloat,
        position: ResolvedDockWindowPosition
    ) -> Bool {
        guard preferences.overflowBehavior == .rescale, availableAxisLength > 0 else {
            return false
        }

        return axisLength(of: contentSize, position: position) > availableAxisLength
    }

    private func axisLength(of size: CGSize, position: ResolvedDockWindowPosition) -> CGFloat {
        position.isVertical ? size.height : size.width
    }

    private func shouldReserveStatusBarLength(
        for contentSize: CGSize,
        availableAxisLength: CGFloat,
        position: ResolvedDockWindowPosition
    ) -> Bool {
        axisLength(of: contentSize, position: position) > availableAxisLength
    }

    private var reservedStatusBarLength: CGFloat {
        NSStatusBar.system.thickness * 4
    }

    private func displayedWindowWidth(
        for contentSize: CGSize,
        displayedAxisLength: CGFloat,
        availableAxisLength: CGFloat,
        horizontalContentPadding: CGFloat,
        position: ResolvedDockWindowPosition
    ) -> CGFloat {
        if position.isVertical {
            return contentSize.width + horizontalContentPadding
        }

        let visibleAxisLength = availableAxisLength > 0
            ? min(max(minimumWidth, displayedAxisLength), availableAxisLength)
            : max(minimumWidth, displayedAxisLength)
        return visibleAxisLength + horizontalContentPadding
    }

    private func displayedWindowHeight(
        for contentSize: CGSize,
        displayedAxisLength: CGFloat,
        verticalContentPadding: CGFloat,
        position: ResolvedDockWindowPosition
    ) -> CGFloat {
        if position.isVertical {
            return displayedAxisLength + verticalContentPadding
        }

        return contentSize.height + verticalContentPadding
    }

    private func displayedChromeSize(
        for contentSize: CGSize,
        displayedAxisLength: CGFloat,
        position: ResolvedDockWindowPosition
    ) -> CGSize {
        if position.isVertical {
            return CGSize(width: contentSize.width, height: displayedAxisLength)
        }

        return CGSize(width: displayedAxisLength, height: contentSize.height)
    }

    private func frameOrigin(
        in screenBounds: CGRect,
        size: CGSize,
        position: ResolvedDockWindowPosition,
        visibilityState: VisibilityState
    ) -> CGPoint {
        let hidden = visibilityState == .hidden

        switch position {
        case .top:
            return CGPoint(
                x: screenBounds.minX + (screenBounds.width - size.width) / 2,
                y: hidden ? screenBounds.maxY : screenBounds.maxY - size.height
            )
        case .left:
            return CGPoint(
                x: hidden ? screenBounds.minX - size.width : screenBounds.minX,
                y: screenBounds.minY + (screenBounds.height - size.height) / 2
            )
        case .right:
            return CGPoint(
                x: hidden ? screenBounds.maxX : screenBounds.maxX - size.width,
                y: screenBounds.minY + (screenBounds.height - size.height) / 2
            )
        case .bottom:
            return CGPoint(
                x: screenBounds.minX + (screenBounds.width - size.width) / 2,
                y: hidden ? screenBounds.minY - size.height : screenBounds.minY
            )
        }
    }

    /// The strip along the screen edge that reveals a hidden dock. It only
    /// spans the dock itself (the chrome, centered in the window), not the
    /// whole edge: a horizontal window is as wide as the screen, so the
    /// cursor at the bottom corner, far from the dock, must not count.
    private func makeRevealTriggerZone(
        in screenBounds: CGRect,
        frame: CGRect,
        chromeAxisLength: CGFloat,
        position: ResolvedDockWindowPosition
    ) -> CGRect {
        let thickness = revealTriggerThickness
        // The zone also reaches one point past the edge: a cursor pinned to
        // the top/right edge can report exactly `maxY`/`maxX`, which a
        // half-open rect ending at the edge would never contain.
        let overhang: CGFloat = 1

        if position.isVertical {
            let length = chromeAxisLength > 0 ? min(chromeAxisLength, frame.height) : frame.height
            let minY = frame.midY - length / 2
            let x = position == .left ? screenBounds.minX - overhang : screenBounds.maxX - thickness
            return CGRect(x: x, y: minY, width: thickness + overhang, height: length)
        }

        let length = chromeAxisLength > 0 ? min(chromeAxisLength, frame.width) : frame.width
        let minX = frame.midX - length / 2
        let y = position == .bottom ? screenBounds.minY - overhang : screenBounds.maxY - thickness
        return CGRect(x: minX, y: y, width: length, height: thickness + overhang)
    }

    private func targetScreen() -> NSScreen? {
        switch preferences.windowDisplayTarget {
        case .primaryDisplay:
            return NSScreen.screens.first ?? NSScreen.main
        case .displayContainingPointer:
            let mouseLocation = NSEvent.mouseLocation
            return NSScreen.screens.first { $0.frame.contains(mouseLocation) }
                ?? screen
                ?? NSScreen.main
                ?? NSScreen.screens.first
        }
    }

    private func updateFullscreenStateAndApply(animated: Bool, confirmingReveal: Bool = false) {
        var observation = computeContentOverlapStateOnTargetScreen()
        // When Docky isn't drawn on the fullscreen Space (Never Show, or the
        // panel staying on the desktop), what's maximized there is
        // irrelevant. Keep the verdict from the desktop we came from:
        // otherwise the dock "unhides" while you're in the fullscreen app and
        // flashes on that desktop as you swipe back, before the maximized
        // window is detected again.
        if observation.isFullscreen,
           preferences.fullscreenBehavior == .neverShow || followsActiveDesktop {
            observation.isMaximized = isMaximizedActiveOnTargetScreen
        }
        let fullscreenChanged = observation.isFullscreen != isFullscreenActiveOnTargetScreen
        let maximizedChanged = observation.isMaximized != isMaximizedActiveOnTargetScreen
        guard fullscreenChanged || maximizedChanged else {
            pendingRevealConfirmation?.cancel()
            pendingRevealConfirmation = nil
            return
        }

        let wasHidingForContent = isContentOverlapActive && !preferences.autohidesWindow
        let previousFullscreen = isFullscreenActiveOnTargetScreen
        let previousMaximized = isMaximizedActiveOnTargetScreen
        isFullscreenActiveOnTargetScreen = observation.isFullscreen
        isMaximizedActiveOnTargetScreen = observation.isMaximized

        // About to slide the dock in because the window it was hiding for
        // went away. The window list reports that transiently mid-swipe (the
        // window has left the on-screen list before the new Space is known),
        // which flashed the dock for a moment. Look again shortly and only
        // reveal if it still holds. SkyLight's Space type isn't transient,
        // so leaving fullscreen by itself needs no second look.
        let trustsReading = fullscreenChanged && !maximizedChanged && observation.fullscreenIsAuthoritative
        if wasHidingForContent, !effectivelyAutohides, !confirmingReveal, !trustsReading {
            isFullscreenActiveOnTargetScreen = previousFullscreen
            isMaximizedActiveOnTargetScreen = previousMaximized
            scheduleRevealConfirmation()
            return
        }
        pendingRevealConfirmation?.cancel()
        pendingRevealConfirmation = nil
        Self.fullscreenLog.debug("overlap: fullscreen=\(observation.isFullscreen) maximized=\(observation.isMaximized) authoritative=\(observation.fullscreenIsAuthoritative)")
        if fullscreenChanged, !observation.isFullscreen {
            scheduleLeaveFullscreenSpace(immediately: true)
        }
        // Entering fullscreen never slides: the panel would be drawn over
        // the fullscreen app for the length of the slide. A pointer still
        // resting where the dock was (it was clicked to get here) doesn't
        // keep it up; it has to reach the edge again.
        let enteringFullscreen = fullscreenChanged && observation.isFullscreen
        if enteringFullscreen, fullscreenHidingActive {
            isPointerInsideWindow = false
        }
        applyEffectiveVisibility(animated: enteringFullscreen ? false : animated)
    }

    private func scheduleRevealConfirmation() {
        guard pendingRevealConfirmation == nil else { return }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingRevealConfirmation = nil
            self.updateFullscreenStateAndApply(animated: true, confirmingReveal: true)
        }
        pendingRevealConfirmation = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + revealConfirmationDelay, execute: workItem)
    }

    private func scheduleFullscreenRecheck() {
        fullscreenRecheckWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.updateFullscreenStateAndApply(animated: true)
        }
        fullscreenRecheckWorkItem = workItem
        // Long enough to cover the macOS fullscreen exit animation, which can
        // run up to ~750 ms with reduce-motion off.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: workItem)
    }

    private struct ContentOverlapObservation {
        var isFullscreen: Bool
        var isMaximized: Bool
        /// The fullscreen verdict came from SkyLight, not the window list.
        var fullscreenIsAuthoritative = false
    }

    private func computeContentOverlapStateOnTargetScreen() -> ContentOverlapObservation {
        guard let screen = targetScreen(),
              let primaryScreenHeight = NSScreen.screens.first?.frame.height
        else {
            return ContentOverlapObservation(isFullscreen: false, isMaximized: false)
        }

        let listOptions: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(listOptions, kCGNullWindowID) as? [[String: Any]] else {
            return ContentOverlapObservation(isFullscreen: false, isMaximized: false)
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frame = screen.frame
        let visibleFrame = screen.visibleFrame
        let dockSide = preferences.windowPosition.resolved(systemOrientation: dockSettings.orientation)
        var fullscreenCandidate = false
        var foundMaximized = false
        var fullscreenCandidatePIDs = Set<pid_t>()

        for info in windows {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }

            let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            if ownerPID == ownPID {
                continue
            }

            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let cgBounds = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }

            // CGWindow uses a flipped Y axis with origin at the top-left of the
            // primary display; convert back to NSScreen space before comparing.
            let nsBounds = CGRect(
                x: cgBounds.minX,
                y: primaryScreenHeight - cgBounds.maxY,
                width: cgBounds.width,
                height: cgBounds.height
            )

            // Fullscreen: window covers the entire NSScreen.frame (including
            // the menubar area). Maximized: window fills a full axis of the
            // visibleFrame flush against Docky's edge, so it falls behind
            // Docky. This catches a true maximize (all four edges flush) as
            // well as a half tile that spans the full axis touching Docky
            // (e.g. tiled right with Docky on the right, or tiled top with
            // Docky on either side), which a strict visibleFrame match misses.
            if Self.rect(nsBounds, matches: frame) {
                fullscreenCandidate = true
                if let ownerPID { fullscreenCandidatePIDs.insert(ownerPID) }
            } else if Self.fillsFullAxisBehindDock(nsBounds, visibleFrame: visibleFrame, dockSide: dockSide) {
                foundMaximized = true
            }
        }

        // SkyLight knows the Space type synchronously; the window-list + AX
        // match is only a fallback for when the SPI can't answer.
        let probed = FullscreenSpaceProbe.currentSpaceIsFullscreen(on: screen)
        let foundFullscreen = probed
            ?? (fullscreenCandidate
                && registryReportsFullscreenWindow(
                    candidatePIDs: fullscreenCandidatePIDs,
                    matching: frame,
                    primaryScreenHeight: primaryScreenHeight
                ))

        return ContentOverlapObservation(
            isFullscreen: foundFullscreen,
            isMaximized: foundMaximized,
            fullscreenIsAuthoritative: probed != nil
        )
    }

    private func registryReportsFullscreenWindow(
        candidatePIDs: Set<pid_t>,
        matching frame: CGRect,
        primaryScreenHeight: CGFloat
    ) -> Bool {
        func fills(_ window: AppWindow) -> Bool {
            guard !window.isMinimized, let axFrame = window.frame else { return false }
            let nsFrame = CGRect(
                x: axFrame.minX,
                y: primaryScreenHeight - axFrame.maxY,
                width: axFrame.width,
                height: axFrame.height
            )
            return Self.rect(nsFrame, matches: frame, tolerance: 2)
        }

        for pid in candidatePIDs {
            if WindowRegistry.shared.liveWindows(for: pid).contains(where: fills) {
                return true
            }
        }

        return WindowRegistry.shared.windows.contains(where: fills)
    }

    private static func rect(_ a: CGRect, matches b: CGRect, tolerance: CGFloat = 1) -> Bool {
        abs(a.minX - b.minX) < tolerance
            && abs(a.minY - b.minY) < tolerance
            && abs(a.width - b.width) < tolerance
            && abs(a.height - b.height) < tolerance
    }

    /// True when `rect` fills a full axis of `visibleFrame` (at least three
    /// edges flush, i.e. a half tile or full maximize) AND is flush against
    /// the edge Docky occupies, meaning it extends into Docky's strip. A
    /// window with a non-flush edge on Docky's side (e.g. tiled to the
    /// opposite half) stays clear and returns false.
    private static func fillsFullAxisBehindDock(
        _ rect: CGRect,
        visibleFrame: CGRect,
        dockSide: ResolvedDockWindowPosition,
        tolerance: CGFloat = 2
    ) -> Bool {
        let flushLeft = abs(rect.minX - visibleFrame.minX) < tolerance
        let flushRight = abs(rect.maxX - visibleFrame.maxX) < tolerance
        let flushBottom = abs(rect.minY - visibleFrame.minY) < tolerance
        let flushTop = abs(rect.maxY - visibleFrame.maxY) < tolerance

        let flushCount = [flushLeft, flushRight, flushBottom, flushTop].filter { $0 }.count
        guard flushCount >= 3 else { return false }

        switch dockSide {
        case .left: return flushLeft
        case .right: return flushRight
        case .bottom: return flushBottom
        case .top: return flushTop
        }
    }
}
