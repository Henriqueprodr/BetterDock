<p align="center">
  <img src="docs/media/icon.png" width="96" height="96" alt="BetterDock icon">
</p>

<h1 align="center">BetterDock</h1>
<p align="center">A Mac dock that changes with what you're doing.</p>
<p align="center">
  <a href="https://github.com/Henriqueprodr/BetterDock/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/Henriqueprodr/BetterDock"></a>
  <img alt="macOS" src="https://img.shields.io/badge/macOS-14%2B-black">
  <img alt="Apple Silicon and Intel" src="https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-universal-orange">
  <img alt="License" src="https://img.shields.io/badge/license-GPLv3-blue">
</p>

<!-- docs/media/demo.gif is produced by the portfolio-media pass -->

BetterDock replaces (or runs next to) the macOS Dock. It shows your calendar, tasks, weather and what's
playing right in the bar, previews windows on hover, and switches between **modes**: sets of apps for
writing, building, studying or a break. It can switch modes by itself when it notices what you're working
on, and you can drive all of it from a terminal or an AI agent.

> BetterDock is a fork of [Docky](https://github.com/josejuanqm/docky) by Jose Quintero, licensed under GPLv3.
> It is independent and not affiliated with or endorsed by the Docky project. See [NOTICE.md](NOTICE.md).

## Features
- **One strip for everything.** Apps, folders that open in place, widgets, Smart Stacks, spacers and dividers. Drag any of them to reorder.
- **Widgets:**
  - Calendar, Reminders, Weather, Batteries, System, Search, Photo Frame
  - Now Playing, with lyrics
  - Notes (Apple Notes or Obsidian), World Clock, Quick Timer, Recent Downloads
  - Git Repo Status, Shortcuts, Quick Links and Web Links
- **Modes.** Each mode decides which apps the dock shows, what counts as on-task, and whether notifications are held.
  - A mode can switch on by itself after a couple of minutes of matching activity.
  - Classification runs on your Mac: rules first, then Apple Intelligence when it's available. You can also let it use Claude through your own Claude Code sign-in.
  - ⌃⌥1–9 switch modes.
- **Focus timer and drift alerts.** The optional Focus Mode adds a countdown before you enter a distracting mode, and a nudge when you drift off-task.
- **Google Calendar and Tasks.** Sign in with Google to get *Up Next* and *Google Tasks* widgets, reminders and gentle nags. You bring your own OAuth client (see [Configuration](#configuration)).
- **Window previews.** Hover a running app to see its windows. A Cmd-Tab-style switcher shows them live.
- **Launchpad and start menu.** A searchable fullscreen launcher, and a start menu that also finds files.
- **Templates and themes.** One-click dock looks (Minimalist, AI-Native, Developer, Writer, Student, Liquid Glass, Taskbar and more) and installable `.dockytheme` files.
- **Scriptable.** The `betterdock` command, an MCP server for agents, and `betterdock://` links for Shortcuts, Raycast or BetterTouchTool.
- **Community widgets.** Loads native `.dockywidget` bundles ([bundle contract](docs/external-widgets.md)).

## Install
```sh
brew install --cask henriqueprodr/tap/betterdock
```
Or download the latest `.zip` from [Releases](https://github.com/Henriqueprodr/BetterDock/releases/latest) and drag **BetterDock.app** to Applications.

**First launch:** builds are ad-hoc signed, not notarized, so macOS will say it "can't verify the developer". Right-click the app, choose **Open**, then **Open** again. Or run:
```sh
xattr -dr com.apple.quarantine /Applications/BetterDock.app
```
BetterDock walks you through the permissions it needs on first launch. Updates come through Homebrew (`brew upgrade --cask betterdock`) or new GitHub releases.

> [!NOTE]
> BetterDock uses private SkyLight / CoreGraphics Services and Accessibility SPI (see `Docky/Private/`) to position
> windows, capture previews and drive the system Dock. That's why it can't be distributed on the Mac App Store.

## Permissions
| Permission | Why | Without it |
|---|---|---|
| Accessibility | Focus and restore individual windows; click menu items for menu actions | Window actions and menu-click actions don't work |
| Screen Recording | Thumbnails for window previews and minimized windows | No window thumbnails |
| Full Disk Access | Preview protected folders (Downloads, Documents, Desktop); read notifications so modes can hold them | No previews of protected folders, and modes can't hold notifications |
| Automation: Finder | Reveal in Finder, open folder, empty Trash | macOS asks the first time you use those actions |
| Automation: System Events | Menu-click actions | Menu-click actions don't work |
| Automation: your browser | Read the current tab's site so modes can classify it (only with Focus Mode on) | Modes judge a browser by the app, not by the site |
| Calendar, Reminders | Calendar and Reminders widgets | Those widgets stay empty |
| Location | Local weather | The Weather widget can't show local conditions |
| Notifications | Nudge reminders while the dock is hidden | Reminders only appear next to the dock |

## Configuration
- **Settings and the CLI.** Settings covers everything. The same settings are also available as `betterdock set <key> <value>` (run `betterdock help` for the list).
- **Modes and templates** are JSON files in `~/Library/Application Support/BetterDock/config/`, with a `_schema.json` next to them. Edit them yourself, or let an agent do it: `betterdock mode author "a Reading mode with Books that holds everything"`.
- **Command line and MCP.** Settings → Automation installs `~/.local/bin/betterdock`. *Add to Claude Code* registers the MCP server (`claude mcp add betterdock -- ~/.local/bin/betterdock mcp`).
- **Claude (optional).** BetterDock uses your locally installed, signed-in [Claude Code](https://docs.anthropic.com/en/docs/claude-code) to write modes and, if you pick that classifier order, to classify activity. BetterDock never stores an API key.
- **Google Calendar and Tasks (optional):**
  1. In Google Cloud Console, enable the Calendar and Tasks APIs.
  2. Create an OAuth client of type *Desktop app* and download its JSON.
  3. Import the JSON in Settings → Nudge.

  If you build BetterDock yourself, you can instead drop the JSON at `Config/Local/GoogleOAuthClient.json` (gitignored) and it gets bundled into your builds. `scripts/build.sh --zip` never bundles it.
- **A different data folder.** `BETTERDOCK_DATA_DIR=/path/to/folder open -n /Applications/BetterDock.app` runs against that folder, which is handy for demos and testing.
- **Update feed and widget marketplace.** Both are off by default. For your own builds, set `SUFeedURL` and `SUPublicEDKey` (Sparkle) or `BDMarketplaceManifestURL` in `Config/Info.plist`.
- **Coming from Docky?** BetterDock imports your settings, themes and widgets from upstream Docky (`gt.quintero.Docky`) on first launch.

## Privacy
- **Everything is stored on your Mac:**
  - settings in the `io.github.henriqueprodr.betterdock` preferences domain
  - data in `~/Library/Application Support/BetterDock`
  - Google tokens in your keychain
- **Network requests:**
  - weather from [Open-Meteo](https://open-meteo.com), using your location
  - lyrics for Now Playing from [LRCLIB](https://lrclib.net)
  - favicons for web links from Google's favicon service
  - the Google Calendar and Tasks APIs, only if you sign in
  - Claude, through the `claude` CLI, only if you turn it on. It then sees app names, window titles and website hosts, but never notification text.
- **No analytics or telemetry.** Settings → Feedback builds a diagnostic zip that you review and attach to a GitHub issue yourself.

## Build from source
Requirements: macOS 14+, Xcode 26 or later.
```sh
git clone https://github.com/Henriqueprodr/BetterDock.git
cd BetterDock
scripts/build.sh                     # → dist/BetterDock.app (Release, universal)
dist/BetterDock.app/Contents/MacOS/BetterDock ctl selftest
```
Or open `Docky.xcodeproj` and run the **Docky** scheme. Sparkle resolves through Swift Package Manager on the first build.

Signing defaults to ad hoc. To sign with your own team, copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig`, or run `CODESIGN_IDENTITY="Apple Development: …" scripts/build.sh`. `scripts/build.sh --install` copies the app to `/Applications`.

## Contributing
See [CONTRIBUTING.md](CONTRIBUTING.md). Report bugs and ideas in [Issues](https://github.com/Henriqueprodr/BetterDock/issues).

## Credits
- [Docky](https://github.com/josejuanqm/docky) by Jose Quintero and its contributors, the project BetterDock is built on.
- [Sparkle](https://github.com/sparkle-project/Sparkle) and [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter). The full list, with licences, is in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License
[GNU General Public License v3.0](LICENSE).
Copyright (C) 2026 Jose Quintero (Docky). Modifications copyright (C) 2026 Henrique Rodrigues.
