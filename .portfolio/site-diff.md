# Corrections for the site entry (`~/projects/open_source/src/data/apps.ts`, slug `betterdocky`)

| Field | Site now | Should be | Why |
|---|---|---|---|
| slug / name / repo | `betterdocky` / BetterDocky / `BetterDocky` | `betterdock` / BetterDock / `BetterDock` | owner renamed the fork |
| license | MIT | GPLv3 | fork of GPLv3 Docky; must stay GPL |
| homebrew | `…/tap/betterdocky` | `brew install --cask henriqueprodr/tap/betterdock` | cask name |
| tagline / description | dock with widgets | add modes, on-device classification, CLI/MCP | main features of the fork |
| capability "Smart Stacks reorder themselves based on time of day" | — | drop or reword: Smart Stacks stack several widgets in one tile that you cycle through | no time-of-day reordering in the code |
| capability "AppleScript: every item and action is scriptable" | — | "Scriptable: `betterdock` CLI, MCP server, `betterdock://` links" | there is no scripting dictionary (sdef); AppleScript is only used outbound |
| underTheHood "WeatherKit" | WeatherKit | Open-Meteo (`api.open-meteo.com`) | WeatherService calls Open-Meteo |
| underTheHood "A scripting dictionary (sdef)" | — | remove | no sdef in the app |
| credits | none | "A fork of Docky by Jose Quintero" | GPL attribution |
