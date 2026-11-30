//
//  BuiltInTemplates.swift
//  Docky
//
//  The bundled template gallery.
//

import Foundation

enum BuiltInTemplates {
    private static func s(_ pairs: [String: Any]) -> [String: AnyJSON] {
        pairs.mapValues(AnyJSON.init)
    }

    static let all: [DockTemplate] = [
        DockTemplate(
            id: "minimalist", name: "Minimalist", summary: "Small icons, no chrome, hides itself. Just your apps.",
            symbol: "minus.rectangle",
            settings: s([
                "tileSize": 42, "magnification": false, "tileSpacing": 2, "tilePadding": 3, "tileVerticalPadding": 6,
                "glass": false, "backdrop": "vibrancy", "tintColor": "#1C1C1E", "tintOpacity": 0.18,
                "cornerRadius": 14, "borderWidth": 0, "indicatorShape": "dot", "badges": true,
                "recentApps": false, "autohide": true, "autohideDelay": 0.2, "autohideAnimation": 0.18,
                "fullscreen": "neverShow", "position": "bottom",
            ]),
            clearsTheme: true, recipe: ["currentApps"], enablesModes: false
        ),
        DockTemplate(
            id: "ai-native", name: "AI-Native", summary: "Modes on the left (Writing, Building, Social…), focus friction, held notifications. The dock follows what you're doing.",
            symbol: "sparkles",
            settings: s([
                "tileSize": 56, "magnification": false, "tileSpacing": 10, "tilePadding": 2, "tileVerticalPadding": 9,
                "glass": false, "backdrop": "vibrancy", "tintColor": "#2A211C", "tintOpacity": 0.32,
                "cornerRadius": 30, "borderWidth": 1, "borderColor": "#5A4A40", "indicatorShape": "dot",
                "indicatorColor": "#FFFFFF", "recentApps": false, "autohide": false, "fullscreen": "neverShow",
                "position": "bottom",
            ]),
            clearsTheme: true, recipe: ["modeSwitcher", "divider", "currentApps"], enablesModes: true
        ),
        DockTemplate(
            id: "hybrid", name: "Minimal + AI", summary: "The minimalist look with the mode switcher and a focus timer.",
            symbol: "circle.lefthalf.filled",
            settings: s([
                "tileSize": 46, "magnification": false, "tileSpacing": 4, "tilePadding": 3, "tileVerticalPadding": 7,
                "glass": false, "backdrop": "vibrancy", "tintColor": "#1C1C1E", "tintOpacity": 0.2,
                "cornerRadius": 22, "borderWidth": 0, "indicatorShape": "dot", "recentApps": false,
                "autohide": false, "fullscreen": "neverShow",
            ]),
            clearsTheme: true, recipe: ["modeSwitcher", "divider", "currentApps", "divider", "focusTimer"], enablesModes: true
        ),
        DockTemplate(
            id: "classic", name: "Classic macOS", summary: "Looks and behaves like the system Dock, magnification included.",
            symbol: "dock.rectangle",
            settings: s([
                "tileSize": 50, "magnification": true, "magnifiedSize": 78, "tileSpacing": 0, "tilePadding": 3,
                "tileVerticalPadding": 8, "glass": true, "glassMaterial": "dock", "tintOpacity": 0.1,
                "cornerRadius": 18, "indicatorShape": "dot", "recentApps": true, "autohide": false,
                "fullscreen": "revealOnEdge", "position": "bottom",
            ]),
            clearsTheme: true, recipe: ["launchpad", "currentApps"], enablesModes: false
        ),
        DockTemplate(
            id: "glass", name: "Liquid Glass", summary: "macOS 26 Liquid Glass with the Dock material and a soft border.",
            symbol: "drop.fill",
            settings: s([
                "tileSize": 54, "magnification": false, "glass": true, "glassMaterial": "dock", "tintOpacity": 0.04,
                "cornerRadius": 26, "borderWidth": 0, "indicatorShape": "pill", "fullscreen": "neverShow",
            ]),
            clearsTheme: true
        ),
        DockTemplate(
            id: "floating-island", name: "Floating Island", summary: "A short dark pill floating above the edge.",
            symbol: "capsule.fill",
            settings: s([
                "tileSize": 44, "magnification": false, "tileSpacing": 6, "tileVerticalPadding": 8, "glass": false,
                "backdrop": "vibrancy", "tintColor": "#0E0E10", "tintOpacity": 0.6, "cornerRadius": 40,
                "borderWidth": 1, "borderColor": "#3A3A3C", "axisSizing": "fitContent", "indicatorShape": "underline",
                "indicatorColor": "#FFFFFF", "recentApps": false, "autohide": false,
            ]),
            clearsTheme: true
        ),
        DockTemplate(
            id: "vertical-sidebar", name: "Vertical Sidebar", summary: "A compact column on the left edge.",
            symbol: "sidebar.left",
            settings: s([
                "position": "left", "tileSize": 42, "magnification": false, "tileSpacing": 4, "cornerRadius": 16,
                "glass": false, "backdrop": "vibrancy", "tintColor": "#1C1C1E", "tintOpacity": 0.25,
                "indicatorShape": "pill", "autohide": false,
            ]),
            clearsTheme: true
        ),
        DockTemplate(
            id: "developer", name: "Developer", summary: "Terminal, editors, Claude and GitHub up front, system stats on the side.",
            symbol: "chevron.left.forwardslash.chevron.right",
            settings: s([
                "tileSize": 48, "magnification": false, "glass": false, "backdrop": "vibrancy", "tintColor": "#0D1117",
                "tintOpacity": 0.55, "cornerRadius": 12, "indicatorShape": "underline", "indicatorColor": "#3FB950",
                "fullscreen": "neverShow",
            ]),
            clearsTheme: true,
            recipe: [
                "modeSwitcher", "divider",
                "app:com.googlecode.iterm2", "app:com.microsoft.VSCode", "app:com.apple.dt.Xcode", "app:com.t3tools.t3code",
                "app:com.anthropic.claudefordesktop", "app:dev.kdrag0n.MacVirt", "app:company.thebrowser.dia",
                "url:https://github.com", "divider", "systemStatus", "divider", "currentApps",
            ],
            enablesModes: true
        ),
        DockTemplate(
            id: "writer", name: "Writer", summary: "Distraction-free writing: notes, docs, a focus timer and what's up next.",
            symbol: "pencil.line",
            settings: s([
                "tileSize": 50, "magnification": false, "glass": false, "backdrop": "vibrancy", "tintColor": "#F4EFE6",
                "tintOpacity": 0.55, "cornerRadius": 22, "indicatorShape": "dot", "indicatorColor": "#8A6A3B",
                "badges": false, "autohide": true, "fullscreen": "neverShow",
            ]),
            clearsTheme: true,
            recipe: [
                "focusTimer", "divider", "app:com.apple.Notes", "app:md.obsidian", "app:com.example.commonplace",
                "app:company.thebrowser.dia", "url:https://docs.google.com", "divider", "nudgeAgenda",
            ]
        ),
        DockTemplate(
            id: "student", name: "Student", summary: "Study tools, flashcards and your tasks and calendar from Nudge.",
            symbol: "graduationcap.fill",
            settings: s([
                "tileSize": 50, "magnification": false, "glass": false, "backdrop": "vibrancy", "tintColor": "#2D2347",
                "tintOpacity": 0.35, "cornerRadius": 20, "indicatorShape": "dot",
            ]),
            clearsTheme: true,
            recipe: [
                "modeSwitcher", "divider", "app:com.example.studytool", "app:com.example.chat", "app:com.example.notes",
                "app:net.ankiweb.launcher", "app:md.obsidian", "app:net.kovidgoyal.calibre", "divider", "nudgeTasks", "calendar",
            ],
            enablesModes: true
        ),
        DockTemplate(
            id: "creator", name: "Creator", summary: "Recording, editing and media with Now Playing.",
            symbol: "camera.aperture",
            settings: s([
                "tileSize": 52, "magnification": true, "magnifiedSize": 72, "glass": false, "backdrop": "vibrancy",
                "tintColor": "#1A1A1A", "tintOpacity": 0.4, "cornerRadius": 20, "indicatorShape": "pill",
            ]),
            clearsTheme: true,
            recipe: [
                "app:com.timpler.screenstudio", "app:com.apple.Photos", "app:com.apple.Preview", "app:com.apple.FinalCut",
                "app:com.blackmagic-design.DaVinciResolve", "app:com.figma.Desktop", "divider", "nowPlaying", "divider", "currentApps",
            ]
        ),
        DockTemplate(
            id: "mono", name: "Mono", summary: "Black, square, terminal-like.",
            symbol: "terminal.fill",
            settings: s([
                "tileSize": 44, "magnification": false, "glass": false, "backdrop": "none", "tintColor": "#000000",
                "tintOpacity": 0.9, "cornerRadius": 0, "borderWidth": 1, "borderColor": "#FFFFFF",
                "indicatorShape": "underline", "indicatorColor": "#FFFFFF", "tileSpacing": 0, "badges": false,
            ]),
            clearsTheme: true
        ),
        DockTemplate(
            id: "zen", name: "Zen", summary: "Nothing until you reach for it: hidden, tiny, no badges, a focus timer first.",
            symbol: "leaf.fill",
            settings: s([
                "tileSize": 38, "magnification": false, "autohide": true, "autohideDelay": 0.6, "autohideAnimation": 0.3,
                "indicatorShape": "none", "badges": false, "recentApps": false, "runningApps": false,
                "glass": false, "backdrop": "vibrancy", "tintOpacity": 0.12, "cornerRadius": 18, "fullscreen": "neverShow",
            ]),
            clearsTheme: true, recipe: ["focusTimer", "divider", "currentApps"]
        ),
        DockTemplate(
            id: "widget-board", name: "Widget Board", summary: "Calendar, weather, music and system stats next to your apps.",
            symbol: "square.grid.3x1.below.line.grid.1x2",
            settings: s(["tileSize": 50, "magnification": false, "cornerRadius": 20, "glass": false, "backdrop": "vibrancy", "tintOpacity": 0.25]),
            clearsTheme: true, recipe: ["calendar", "weather", "nowPlaying", "systemStatus", "divider", "currentApps"]
        ),
        DockTemplate(
            id: "compact", name: "Compact", summary: "Small and dense for small screens.",
            symbol: "rectangle.compress.vertical",
            settings: s(["tileSize": 34, "magnification": true, "magnifiedSize": 56, "tileSpacing": 0, "tilePadding": 2, "tileVerticalPadding": 4, "cornerRadius": 10]),
            clearsTheme: true
        ),
        DockTemplate(
            id: "big-and-bold", name: "Big & Bold", summary: "Large tiles, easy targets.",
            symbol: "textformat.size.larger",
            settings: s(["tileSize": 78, "magnification": false, "tileSpacing": 6, "cornerRadius": 28, "indicatorShape": "pill"]),
            clearsTheme: true
        ),
        DockTemplate(
            id: "night", name: "Night", summary: "Dim, warm, easy on the eyes.",
            symbol: "moon.stars.fill",
            settings: s([
                "glass": false, "backdrop": "vibrancy", "tintColor": "#101418", "tintOpacity": 0.7, "cornerRadius": 20,
                "indicatorShape": "dot", "indicatorColor": "#F5A524", "dimIdleApps": true,
            ]),
            clearsTheme: true
        ),
        DockTemplate(
            id: "snow-leopard", name: "Snow Leopard", summary: "The 2009 glass shelf, with period icons.",
            symbol: "pawprint.fill", themeID: "snow-leopard"
        ),
        DockTemplate(
            id: "windows", name: "Windows Taskbar", summary: "A full-width taskbar with a Start button.",
            symbol: "window.horizontal", themeID: "windows"
        ),
        DockTemplate(
            id: "from-macos-dock", name: "From macOS Dock", summary: "Rebuild the dock from the apps in your system Dock.",
            symbol: "arrow.down.doc", recipe: ["launchpad", "systemDockApps"]
        ),
    ]
}
