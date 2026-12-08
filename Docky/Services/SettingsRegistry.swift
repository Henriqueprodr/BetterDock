//
//  SettingsRegistry.swift
//  Docky
//
//  Named, typed, live-applied settings. One table drives `betterdock set`,
//  the MCP server's get_setting/set_setting, mode appearance overrides
//  and templates, so anything listed here can be changed by hand, by a
//  script, or by an agent without restarting Docky.
//
//  Names are short and stable ("tileSize", "tintColor"); values are JSON
//  (numbers, booleans, strings, "#RRGGBB" colors, enum raw values).
//

import AppKit
import Foundation

enum SettingsRegistryError: LocalizedError {
    case unknownSetting(String)
    case invalidValue(String, expected: String)

    var errorDescription: String? {
        switch self {
        case let .unknownSetting(name):
            return "Unknown setting \"\(name)\". Run `betterdock settings` for the list."
        case let .invalidValue(name, expected):
            return "Invalid value for \(name): expected \(expected)."
        }
    }
}

final class SettingsRegistry {
    static let shared = SettingsRegistry()

    struct Descriptor {
        let name: String
        let summary: String
        /// "number 16...128", "bool", "color", "one of: a, b"
        let valueType: String
        let get: () -> AnyJSON
        let set: (AnyJSON) throws -> Void
    }

    private(set) var descriptors: [String: Descriptor] = [:]
    var names: [String] { descriptors.keys.sorted() }

    private init() {
        register()
    }

    func get(_ name: String) -> AnyJSON? {
        descriptors[name]?.get()
    }

    @discardableResult
    func set(_ name: String, value: AnyJSON) throws -> AnyJSON {
        guard let descriptor = descriptors[name] else { throw SettingsRegistryError.unknownSetting(name) }
        try descriptor.set(value)
        StatusPublisher.shared.scheduleWrite()
        return descriptor.get()
    }

    /// Accepts the loose string forms a shell passes ("true", "52", "#FFAA00").
    @discardableResult
    func set(_ name: String, string: String) throws -> AnyJSON {
        if let data = string.data(using: .utf8), let json = try? JSONDecoder().decode(AnyJSON.self, from: data) {
            return try set(name, value: json)
        }
        return try set(name, value: .string(string))
    }

    func snapshot() -> [String: AnyJSON] {
        descriptors.mapValues { $0.get() }
    }

    func describeAll() -> [[String: String]] {
        names.compactMap { descriptors[$0] }.map { ["name": $0.name, "type": $0.valueType, "summary": $0.summary] }
    }

    // MARK: Table

    private func add(_ descriptor: Descriptor) {
        descriptors[descriptor.name] = descriptor
    }

    private func number(
        _ name: String, _ summary: String, range: ClosedRange<Double>,
        get: @escaping () -> Double, set: @escaping (Double) -> Void
    ) {
        add(Descriptor(
            name: name, summary: summary,
            valueType: "number \(Self.format(range.lowerBound))...\(Self.format(range.upperBound))",
            get: { .number(get()) },
            set: { value in
                guard let number = value.doubleValue else {
                    throw SettingsRegistryError.invalidValue(name, expected: "a number")
                }
                set(min(max(number, range.lowerBound), range.upperBound))
            }
        ))
    }

    private func bool(_ name: String, _ summary: String, get: @escaping () -> Bool, set: @escaping (Bool) -> Void) {
        add(Descriptor(
            name: name, summary: summary, valueType: "bool",
            get: { .bool(get()) },
            set: { value in
                guard let flag = value.boolValue else { throw SettingsRegistryError.invalidValue(name, expected: "true or false") }
                set(flag)
            }
        ))
    }

    private func choice<E: RawRepresentable & CaseIterable>(
        _ name: String, _ summary: String, _ type: E.Type,
        get: @escaping () -> E, set: @escaping (E) -> Void
    ) where E.RawValue == String {
        let options = E.allCases.map(\.rawValue)
        add(Descriptor(
            name: name, summary: summary, valueType: "one of: \(options.joined(separator: ", "))",
            get: { .string(get().rawValue) },
            set: { value in
                guard let raw = value.stringValue, let parsed = E(rawValue: raw) else {
                    throw SettingsRegistryError.invalidValue(name, expected: options.joined(separator: ", "))
                }
                set(parsed)
            }
        ))
    }

    private func color(_ name: String, _ summary: String, get: @escaping () -> DockColor?, set: @escaping (DockColor?) -> Void) {
        add(Descriptor(
            name: name, summary: summary, valueType: "color \"#RRGGBB\" or null",
            get: { get().map { .string(Self.hex($0)) } ?? .null },
            set: { value in
                if case .null = value { set(nil); return }
                guard let hex = value.stringValue, let color = Self.color(fromHex: hex) else {
                    throw SettingsRegistryError.invalidValue(name, expected: "\"#RRGGBB\"")
                }
                set(color)
            }
        ))
    }

    private func register() {
        let prefs = DockyPreferences.shared
        let dock = DockSettingsService.shared

        // Size & layout
        number("tileSize", "Icon size in points", range: 16...128,
               get: { Double(dock.tileSize) }, set: { dock.setTileSize(CGFloat($0)) })
        bool("magnification", "Magnify icons under the pointer",
             get: { dock.magnification }, set: { dock.setMagnification($0) })
        number("magnifiedSize", "Magnified icon size in points", range: 16...256,
               get: { Double(dock.largeSize) }, set: { dock.setLargeSize(CGFloat($0)) })
        choice("position", "Screen edge", DockWindowPosition.self,
               get: { prefs.windowPosition }, set: { prefs.windowPosition = $0 })
        choice("axisSizing", "Fit content or span the whole edge", DockWindowAxisSizing.self,
               get: { prefs.windowAxisSizing }, set: { prefs.windowAxisSizing = $0 })
        number("tileSpacing", "Space between tiles", range: 0...40,
               get: { Double(prefs.tileSpacing) }, set: { prefs.tileSpacing = CGFloat($0) })
        number("tilePadding", "Padding inside each tile", range: 0...30,
               get: { Double(prefs.tileIconPadding) }, set: { prefs.tileIconPadding = CGFloat($0) })
        number("tileVerticalPadding", "Padding above and below tiles", range: 0...40,
               get: { Double(prefs.tileVerticalPadding) }, set: { prefs.tileVerticalPadding = CGFloat($0) })
        choice("tileShape", "Icon clip shape", DockClipShape.self,
               get: { prefs.tileClipShape }, set: { prefs.tileClipShape = $0 })
        number("widgetTextScale", "Widget text scale", range: 0.5...2,
               get: { Double(prefs.widgetTextScale) }, set: { prefs.widgetTextScale = CGFloat($0) })

        // Look
        bool("glass", "Liquid Glass chrome (macOS 26)",
             get: { !prefs.disablesGlassLook }, set: { prefs.disablesGlassLook = !$0 })
        add(Descriptor(
            name: "glassMaterial", summary: "Liquid Glass variant",
            valueType: "one of: \(DockLiquidGlassVariant.allCases.map { "\($0)" }.joined(separator: ", "))",
            get: { .string("\(prefs.liquidGlassVariant)") },
            set: { value in
                guard let raw = value.stringValue,
                      let variant = DockLiquidGlassVariant.allCases.first(where: { "\($0)" == raw })
                        ?? Int(raw).flatMap(DockLiquidGlassVariant.init(rawValue:))
                else { throw SettingsRegistryError.invalidValue("glassMaterial", expected: "regular, clear, dock, bubbles, control") }
                prefs.liquidGlassVariant = variant
            }
        ))
        choice("backdrop", "Blur behind the dock", DockBackdropStyle.self,
               get: { prefs.windowBackdropStyle }, set: { prefs.windowBackdropStyle = $0 })
        color("tintColor", "Dock background tint", get: { prefs.windowTintColor }, set: { prefs.windowTintColor = $0 })
        number("tintOpacity", "Dock background opacity", range: 0...1,
               get: { Double(prefs.windowTintOpacity) }, set: { prefs.windowTintOpacity = CGFloat($0) })
        number("cornerRadius", "Dock corner radius", range: 0...64,
               get: { Double(prefs.windowCornerRadius) }, set: { prefs.windowCornerRadius = CGFloat($0) })
        number("borderWidth", "Dock border width", range: 0...6,
               get: { Double(prefs.windowBorderWidth) }, set: { prefs.windowBorderWidth = CGFloat($0) })
        color("borderColor", "Dock border color", get: { prefs.windowBorderColor }, set: { prefs.windowBorderColor = $0 })
        choice("indicatorShape", "Running-app indicator", DockTileIndicatorShape.self,
               get: { prefs.activeIndicatorShape }, set: { prefs.activeIndicatorShape = $0 })
        color("indicatorColor", "Running-app indicator color",
              get: { prefs.activeIndicatorColor }, set: { prefs.activeIndicatorColor = $0 })
        bool("badges", "Show app badges", get: { prefs.showsAppBadges }, set: { prefs.showsAppBadges = $0 })
        bool("dimIdleApps", "Dim hidden and idle apps", get: { prefs.dimsIdleAppIcons }, set: { prefs.dimsIdleAppIcons = $0 })
        bool("runningApps", "Show running apps that aren't pinned",
             get: { prefs.showsRunningApps }, set: { prefs.showsRunningApps = $0 })
        bool("recentApps", "Show recent apps", get: { !prefs.hidesRecentApps }, set: { prefs.hidesRecentApps = !$0 })
        bool("showFinder", "Show the Finder tile", get: { !prefs.hidesFinderTile }, set: { prefs.hidesFinderTile = !$0 })
        bool("showTrash", "Show the Trash tile", get: { !prefs.hidesTrashTile }, set: { prefs.hidesTrashTile = !$0 })
        bool("focusModeEnabled", "Enable Focus Mode drift alerts and entry friction",
             get: { ModeStore.shared.isFocusModeEnabled }, set: { ModeStore.shared.isFocusModeEnabled = $0 })
        bool("startsTimerOnModeClick", "Start a focus timer when clicking the active mode",
             get: { ModeStore.shared.startsTimerOnModeClick }, set: { ModeStore.shared.startsTimerOnModeClick = $0 })
        bool("showsAdjacentModesInSwitcher", "Show other mode icons next to the active mode in the dock",
             get: { ModeStore.shared.showsAdjacentModesInSwitcher }, set: { ModeStore.shared.showsAdjacentModesInSwitcher = $0 })

        // Behavior
        bool("autohide", "Hide the dock until the pointer reaches the edge",
             get: { prefs.autohidesWindow }, set: { prefs.autohidesWindow = $0 })
        number("autohideDelay", "Seconds before hiding", range: 0...5,
               get: { prefs.autohideWindowDelay }, set: { prefs.autohideWindowDelay = $0 })
        number("autohideAnimation", "Hide/show animation seconds", range: 0...1,
               get: { prefs.autohideAnimationDuration }, set: { prefs.autohideAnimationDuration = $0 })
        choice("revealCurve", "Hide/show animation easing", DockRevealCurve.self,
               get: { prefs.revealCurve }, set: { prefs.revealCurve = $0 })
        choice("fullscreen", "Behavior on fullscreen apps", DockFullscreenBehavior.self,
               get: { prefs.fullscreenBehavior }, set: { prefs.fullscreenBehavior = $0 })
        number("fullscreenRevealDelay", "Edge dwell before revealing over fullscreen apps", range: 0...2,
               get: { prefs.fullscreenRevealDelay }, set: { prefs.fullscreenRevealDelay = $0 })
        choice("maximizedWindows", "Behavior with maximized windows", MaximizedWindowBehavior.self,
               get: { prefs.maximizedWindowBehavior }, set: { prefs.maximizedWindowBehavior = $0 })
        bool("hideSystemDock", "Hide the macOS Dock", get: { prefs.hidesSystemDock }, set: { prefs.hidesSystemDock = $0 })

        // Context
        add(Descriptor(
            name: "theme", summary: "Active theme id (null for none)", valueType: "string or null",
            get: { ThemeManager.shared.activeThemeID.map(AnyJSON.string) ?? .null },
            set: { value in
                if case .null = value { ThemeManager.shared.clearActive(); return }
                guard let id = value.stringValue else { throw SettingsRegistryError.invalidValue("theme", expected: "a theme id") }
                ThemeManager.shared.setActive(id)
            }
        ))
        add(Descriptor(
            name: "profile", summary: "Active dock profile (id or name)", valueType: "string",
            get: { .string(ProfileService.shared.activeProfile?.name ?? "") },
            set: { value in
                guard let key = value.stringValue,
                      let match = ProfileService.shared.profiles.first(where: {
                          $0.id == key || $0.name.caseInsensitiveCompare(key) == .orderedSame
                      })
                else { throw SettingsRegistryError.invalidValue("profile", expected: "a profile id or name") }
                ProfileService.shared.setActiveProfile(id: match.id)
            }
        ))
    }

    // MARK: Helpers

    private static func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    static func hex(_ color: DockColor) -> String {
        String(format: "#%02X%02X%02X",
               Int((color.red * 255).rounded()), Int((color.green * 255).rounded()), Int((color.blue * 255).rounded()))
    }

    static func color(fromHex string: String) -> DockColor? {
        var hex = string.trimmingCharacters(in: .whitespaces)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return DockColor(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
