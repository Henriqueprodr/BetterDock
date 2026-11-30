//
//  SeedModes.swift
//  Docky
//
//  Starter modes written on first launch, built from the apps in the
//  user's dock folders (AI Tools, Software Development, Study Tools,
//  Messaging, Note-Taking, Utilities). They're ordinary mode files:
//  edit, delete, or have an agent rewrite them.
//

import Foundation

enum SeedModes {
    private static let socialApps = [
        "ru.keepcoder.Telegram", "net.whatsapp.WhatsApp", "com.hnc.Discord",
        "web:x.com", "web:twitter.com", "web:instagram.com", "web:reddit.com",
        "web:youtube.com", "web:tiktok.com", "web:facebook.com",
    ]

    /// Work modes switch themselves on after two minutes of confident
    /// matching activity, so modes do something without a click.
    static let autoActivatingIDs: Set<String> = ["writing", "building", "studying"]
    static let autoActivateSeconds: Double = 120

    static let all: [FocusMode] = base.map { mode in
        guard autoActivatingIDs.contains(mode.id) else { return mode }
        var mode = mode
        mode.autoActivate = .init(onActivitySeconds: autoActivateSeconds)
        return mode
    }

    private static let base: [FocusMode] = [
        FocusMode(
            id: "writing",
            name: "Writing",
            symbol: "pencil.line",
            color: "#C98A2E",
            order: 10,
            apps: .init(
                focus: [
                    "com.apple.Notes", "md.obsidian", "com.example.commonplace", "com.example.notes",
                    "com.anthropic.claudefordesktop", "company.thebrowser.dia",
                    "web:docs.google.com", "web:notion.so", "web:drive.google.com",
                ],
                distracting: socialApps,
                dock: [
                    "company.thebrowser.dia", "com.apple.Notes", "md.obsidian", "com.example.commonplace",
                    "com.anthropic.claudefordesktop", "https://docs.google.com", "https://drive.google.com",
                ]
            ),
            notifications: .init(default: .hold, breakthrough: [.timeSensitive, .vip, .reminders]),
            drift: .init(graceSeconds: 90, action: .nudge),
            focusTimer: .init(defaultMinutes: 50, breakMinutes: 10),
            classifierHint: "Long-form writing: essays, blog posts, notes, documents, drafting and editing prose."
        ),
        FocusMode(
            id: "building",
            name: "Building",
            symbol: "hammer.fill",
            color: "#3F7DD8",
            order: 20,
            apps: .init(
                focus: [
                    "com.googlecode.iterm2", "com.microsoft.VSCode", "com.t3tools.t3code",
                    "com.anthropic.claudefordesktop", "dev.kdrag0n.MacVirt", "com.docker.docker",
                    "com.example.craft", "com.apple.dt.Xcode",
                    "web:github.com", "web:localhost", "web:vercel.com", "web:stackoverflow.com",
                ],
                distracting: socialApps,
                dock: [
                    "company.thebrowser.dia", "com.googlecode.iterm2", "com.microsoft.VSCode",
                    "com.t3tools.t3code", "com.anthropic.claudefordesktop", "dev.kdrag0n.MacVirt",
                    "https://github.com",
                ]
            ),
            notifications: .init(default: .hold, breakthrough: [.timeSensitive, .vip, .reminders]),
            drift: .init(graceSeconds: 120, action: .nudge),
            focusTimer: .init(defaultMinutes: 90, breakMinutes: 15),
            classifierHint: "Programming and building software: editors, terminals, code review, docs, debugging, deploying."
        ),
        FocusMode(
            id: "studying",
            name: "Studying",
            symbol: "book.fill",
            color: "#7B5CD6",
            order: 30,
            apps: .init(
                focus: [
                    "com.example.studytool", "com.example.chat", "com.example.notes", "net.ankiweb.launcher",
                    "com.apple.Notes", "md.obsidian", "net.kovidgoyal.calibre", "com.apple.Preview",
                ],
                distracting: socialApps,
                dock: [
                    "company.thebrowser.dia", "com.example.studytool", "com.example.chat", "com.example.notes",
                    "net.ankiweb.launcher", "md.obsidian", "net.kovidgoyal.calibre",
                ]
            ),
            notifications: .init(default: .hold, breakthrough: [.timeSensitive, .reminders]),
            drift: .init(graceSeconds: 60, action: .nudge),
            focusTimer: .init(defaultMinutes: 45, breakMinutes: 10),
            classifierHint: "Studying: reading papers and textbooks, flashcards, lecture notes, coursework, research."
        ),
        FocusMode(
            id: "social",
            name: "Social",
            symbol: "bubble.left.and.bubble.right.fill",
            color: "#D9645A",
            order: 40,
            apps: .init(
                focus: socialApps,
                dock: ["ru.keepcoder.Telegram", "net.whatsapp.WhatsApp", "com.hnc.Discord", "company.thebrowser.dia"]
            ),
            entryFriction: .init(seconds: 30, when: .leavingFocusMode, allowSkip: false),
            notifications: .init(default: .allow),
            classifierHint: "Messaging and social media: chats, DMs, feeds, video."
        ),
        FocusMode(
            id: "admin",
            name: "Admin",
            symbol: "tray.full.fill",
            color: "#6B7280",
            order: 50,
            apps: .init(
                focus: [
                    "com.apple.systempreferences", "com.apple.Passwords", "com.apple.mail",
                    "com.apple.iCal", "com.local.Nudge", "web:mail.google.com", "web:calendar.google.com",
                ],
                dock: [
                    "company.thebrowser.dia", "com.apple.systempreferences", "com.apple.Passwords",
                    "com.apple.iCal", "https://mail.google.com", "https://calendar.google.com",
                ]
            ),
            notifications: .init(default: .allow),
            classifierHint: "Email, calendar, scheduling, accounts, settings, errands and other admin."
        ),
        FocusMode(
            id: "break",
            name: "Break",
            symbol: "cup.and.saucer.fill",
            color: "#2E9E6A",
            order: 60,
            notifications: .init(default: .allow),
            focusTimer: .init(defaultMinutes: 10),
            classifierHint: "Resting: music, videos, games, browsing for fun."
        ),
    ]
}
