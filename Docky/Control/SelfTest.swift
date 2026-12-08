//
//  SelfTest.swift
//  Docky
//
//  `dockyctl selftest`: checks the pure logic behind modes without the UI
//  (rule classifier, deadline extraction, schedules, mode file round-trip,
//  template recipes) and, with --claude, a real round-trip through the
//  user's Claude Code login.
//

import Foundation

enum SelfTest {
    private static var failures = 0
    private static var passes = 0

    private static func check(_ condition: Bool, _ name: String) {
        if condition {
            passes += 1
            print("  ✓ \(name)")
        } else {
            failures += 1
            print("  ✗ \(name)")
        }
    }

    static func run(includeClaude: Bool) -> Int32 {
        print("Rules")
        let writing = SeedModes.all.first { $0.id == "writing" }!
        let modes = SeedModes.all
        let rules = RuleClassifier()

        let on = blocking { await rules.classify(activity: snapshot("md.obsidian"), modes: modes, active: writing) }
        check(on??.onTask == true && on??.tier == .rules, "Obsidian is on-task in Writing")

        let off = blocking { await rules.classify(activity: snapshot("ru.keepcoder.Telegram"), modes: modes, active: writing) }
        check(off??.onTask == false, "Telegram is a distraction in Writing")

        let web = blocking { await rules.classify(activity: snapshot("company.thebrowser.dia", host: "docs.google.com"), modes: modes, active: writing) }
        check(web??.onTask == true, "docs.google.com in Dia is on-task in Writing")

        let parent = blocking { await rules.classify(activity: snapshot("company.thebrowser.dia", host: "m.youtube.com"), modes: modes, active: writing) }
        check(parent??.onTask == false, "m.youtube.com matches web:youtube.com")

        let other = blocking { await rules.classify(activity: snapshot("com.googlecode.iterm2"), modes: modes, active: writing) }
        check(other??.modeID == "building" && other??.onTask == false, "iTerm belongs to Building")

        let neutral = blocking { await rules.classify(activity: snapshot("com.apple.finder"), modes: modes, active: writing) }
        check(neutral??.onTask == nil, "Finder is neutral")

        let unknown = blocking { await rules.classify(activity: snapshot("com.example.unknown"), modes: modes, active: writing) }
        check(unknown == .some(nil), "Unknown apps escalate to a model tier")

        print("Notifications")
        let slack = IncomingNotification(id: "1", bundleIdentifier: "com.tinyspeck.slackmacgap", appName: "Slack", title: "Maya Chen", subtitle: "#launch", body: "can you sign off on the launch post? it goes out at 3", date: Date())
        let verdict = blocking { await rules.classify(notification: slack, modes: modes, active: writing) }
        check(verdict??.urgency == .timeSensitive, "sign-off request is time-sensitive")
        check(verdict??.deadline == "needs your answer before 3pm", "deadline \"goes out at 3\" → before 3pm")
        check(RuleClassifier.deadlinePhrase(in: "lunch by noon?") == "needs your answer before noon", "deadline \"by noon\"")
        check(RuleClassifier.isUrgent(text: "newsletter: weekly digest", bundle: nil) == false, "newsletters aren't urgent")

        print("Schedules")
        let window = ScheduleWindow(string: "mon-fri 09:00-12:00")
        var components = DateComponents(year: 2026, month: 11, day: 30, hour: 10, minute: 0) // a Monday
        let monday = Calendar.current.date(from: components)!
        components.day = 29
        let sunday = Calendar.current.date(from: components)!
        check(window?.contains(monday) == true, "Mon 10:00 is inside mon-fri 09:00-12:00")
        check(window?.contains(sunday) == false, "Sun 10:00 is outside")
        check(ScheduleWindow(string: "22:00-02:00")?.contains(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 1))!) == true, "overnight window wraps")

        print("Mode files")
        let encoded = try? JSONEncoder().encode(writing)
        let decoded = encoded.flatMap { try? JSONDecoder().decode(FocusMode.self, from: $0) }
        check(decoded == writing, "mode JSON round-trips")
        let minimal = try? JSONDecoder().decode(FocusMode.self, from: Data(#"{"id":"x","name":"X"}"#.utf8))
        check(minimal?.name == "X", "minimal mode file is valid")
        check(FocusMode(id: "", name: "Deep Work!").normalized().id == "deep-work", "ids are slugged")

        print("Settings")
        check(SettingsRegistry.color(fromHex: "#C98A2E").map(SettingsRegistry.hex) == "#C98A2E", "hex colors round-trip")

        print("Templates")
        check(Set(BuiltInTemplates.all.map(\.id)).count == BuiltInTemplates.all.count, "template ids are unique")
        let unknownSettings = BuiltInTemplates.all.flatMap { ($0.settings ?? [:]).keys }.filter { SettingsRegistry.shared.descriptors[$0] == nil }
        check(unknownSettings.isEmpty, "templates only use known settings \(unknownSettings)")

        print("Icons")
        check(
            IconCacheService.enclosingAppBundlePath(for: "/Applications/Personal Assistant.app/Contents/Resources/icon.icns")
                == "/Applications/Personal Assistant.app",
            "extracts enclosing .app path from resource change"
        )
        check(
            IconCacheService.enclosingAppBundlePath(for: "/Applications/Utilities/Terminal.app/Icon\r")
                == "/Applications/Utilities/Terminal.app",
            "extracts nested .app path from custom Icon file"
        )
        check(
            IconCacheService.enclosingAppBundlePath(for: "/Applications/.Personal Assistant.app.icon-stage/Contents/Resources/icon.icns") == nil,
            "ignores dot-prefixed staging bundles"
        )
        check(
            IconCacheService.shouldInvalidateAppEvent(
                path: "/Applications/Personal Assistant.app/Contents/Resources/icon.icns",
                appBundlePath: "/Applications/Personal Assistant.app",
                flags: 0
            ),
            "invalidates on Resources/.icns writes"
        )
        check(
            !IconCacheService.shouldInvalidateAppEvent(
                path: "/Applications/Personal Assistant.app/Contents/_CodeSignature/CodeResources",
                appBundlePath: "/Applications/Personal Assistant.app",
                flags: 0
            ),
            "ignores _CodeSignature writes"
        )
        let beforeRev = IconCacheService.shared.revision
        let finderBundle = "com.apple.finder"
        _ = IconCacheService.shared.icon(forBundleIdentifier: finderBundle)
        check(IconCacheService.shared.cachedIcon(forBundleIdentifier: finderBundle) != nil, "caches icon on read")
        IconCacheService.shared.invalidate(bundleIdentifiers: [finderBundle])
        let afterRev = blocking { @MainActor in IconCacheService.shared.revision } ?? beforeRev
        check(IconCacheService.shared.cachedIcon(forBundleIdentifier: finderBundle) == nil, "evicts cached icon cleanly")
        check(afterRev > beforeRev, "bumps observable revision after invalidation")

        if CommandLine.arguments.contains("--models") {
            print("Model tiers")
            let ambiguous = ActivitySnapshot(bundleIdentifier: "com.example.editor", appName: "Scrivener", windowTitle: "Chapter 3 – Draft.scriv", host: nil, idleSeconds: 0, timestamp: Date())
            let foundation = FoundationModelsClassifier()
            let fmAvailable = blocking { await foundation.isAvailable() } ?? false
            print("  · Apple Intelligence available: \(fmAvailable)")
            if fmAvailable {
                let started = Date()
                let result = blocking { await foundation.classify(activity: ambiguous, modes: modes, active: writing) }
                print("  · \(String(format: "%.2f", Date().timeIntervalSince(started)))s → \(String(describing: result ?? nil))")
                check(result??.modeID == "writing", "Foundation Models puts a Scrivener draft in Writing")
            }
            let ollama = OllamaClassifier()
            let ollamaAvailable = blocking { await ollama.isAvailable() } ?? false
            print("  · Ollama available: \(ollamaAvailable) (model \(ollama.model))")
            if ollamaAvailable {
                let started = Date()
                let result = blocking { await ollama.classify(activity: ambiguous, modes: modes, active: writing) }
                print("  · \(String(format: "%.2f", Date().timeIntervalSince(started)))s → \(String(describing: result ?? nil))")
                check(result??.modeID == "writing", "Ollama puts a Scrivener draft in Writing")
            }
        }

        if includeClaude {
            print("Claude")
            let status = blocking { await ClaudeCLI.shared.authStatus() }
            print("  · \(status?.summary ?? "?")")
            check(status?.isUsable == true, "signed in")
            let reply = blocking { try? await ClaudeCLI.shared.ask("Reply with exactly: ok", timeout: 90) }
            check(reply??.result?.lowercased().contains("ok") == true, "one-shot prompt")
            let schema: [String: Any] = ["type": "object", "properties": ["n": ["type": "integer"]], "required": ["n"]]
            let structured = blocking { try? await ClaudeCLI.shared.ask("Return n = 7.", schema: schema, timeout: 90) }
            check(structured??.structuredOutput?["n"]?.doubleValue == 7, "structured output (--json-schema)")
            let classifier = ClaudeClassifier()
            check(blocking { await classifier.isAvailable() } == true, "Claude classifier tier is available")
            let draft = ActivitySnapshot(bundleIdentifier: "com.example.editor", appName: "Scrivener", windowTitle: "Chapter 3 – Draft.scriv", host: nil, idleSeconds: 0, timestamp: Date())
            let started = Date()
            let verdict = blocking { await classifier.classify(activity: draft, modes: modes, active: writing) }
            print("  · \(String(format: "%.2f", Date().timeIntervalSince(started)))s → \(String(describing: verdict ?? nil))")
            check(verdict??.modeID == "writing", "Claude puts a Scrivener draft in Writing")
        }

        print("\(passes) passed, \(failures) failed")
        return failures == 0 ? 0 : 1
    }

    private static func snapshot(_ bundle: String, host: String? = nil) -> ActivitySnapshot {
        ActivitySnapshot(bundleIdentifier: bundle, appName: bundle, windowTitle: nil, host: host, idleSeconds: 0, timestamp: Date())
    }

    /// Runs async work to completion from the synchronous CLI. Spins the
    /// main run loop instead of blocking it, because main-actor work (most
    /// of the app's types) is scheduled there.
    private static func blocking<T>(_ work: @escaping () async -> T) -> T? {
        let box = Box<T>()
        Task { @MainActor in
            box.value = await work()
            box.done = true
        }
        while !box.done {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return box.value
    }

    // nonisolated: a main-actor-isolated deinit on this generic class crashes
    // the Swift 6.3 optimizer in Release builds.
    private nonisolated final class Box<T>: @unchecked Sendable {
        var value: T?
        var done = false
    }
}
