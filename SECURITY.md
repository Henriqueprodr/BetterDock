# Security

Please report vulnerabilities privately through GitHub's **Report a vulnerability** (Security → Advisories) on this repository, rather than in a public issue. You'll get a response within a week.

BetterDock runs locally and holds powerful permissions, so these areas matter most:

- **Permissions it can hold:** Accessibility, Screen Recording, Full Disk Access (used to read the macOS notification database), Automation for Finder, System Events and browsers, Calendar, Reminders, Location.
- **Secrets:** Google OAuth tokens and an imported OAuth client are stored in the macOS keychain. BetterDock stores no Claude credentials; it calls the user's own `claude` CLI.
- **Code it runs:** native `.dockywidget` plugins are loaded in-process without sandboxing; `betterdock://install-widget` links are off by default and confirmed before download. Mode actions can run shell commands the user (or an agent with MCP access) wrote into a mode file.
- **Local control surfaces:** the `betterdock` CLI and MCP server talk to the running app through a distributed notification (any process in your login session can post one) and reply files in `~/Library/Application Support/BetterDock/state`.
- **Network endpoints:** Open-Meteo, LRCLIB, Google's favicon service, Google OAuth/Calendar/Tasks APIs (only when signed in).

Supported versions: the latest release.
