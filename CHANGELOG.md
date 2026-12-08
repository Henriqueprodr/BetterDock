# Changelog

All notable changes to BetterDock. Versions follow [semver](https://semver.org); the version lives in `MARKETING_VERSION` (Docky.xcodeproj).

## [0.1.0] — unreleased

First release of BetterDock, a fork of [Docky](https://github.com/josejuanqm/docky) 0.9.x.

### Added
- Modes: workspaces that change the dock's apps, hold notifications and detect drift, with on-device classification (rules, Apple Intelligence) and optional Claude via Claude Code; Focus Mode, focus timer, ⌃⌥1–9 hotkeys.
- Google Calendar and Tasks through the Nudge engine: *Up Next* and *Google Tasks* widgets, reminders, nags and a task panel.
- Widgets: Notes, World Clock, Quick Timer, Recent Downloads, Git Repo Status, Shortcuts, Quick Links.
- `betterdock` CLI, MCP server and `betterdock://` URL commands; dock templates.
- Start-menu file search, reworked window previews, reveal easing curves, Show Finder / Show Trash toggles.
- Import of settings from upstream Docky and from pre-release builds of this fork.

### Changed
- New name, app icon, bundle id (`io.github.henriqueprodr.betterdock`) and data folder.
- Icons reload automatically when apps change on disk.

### Removed
- Upstream's Sparkle update feed and signing key, widget marketplace endpoint, sponsorship links, demo media and the Snow Leopard icon theme.
